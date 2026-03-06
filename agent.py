import json
import base64
import os
import boto3
from bedrock_agentcore import BedrockAgentCoreApp, RequestContext

app = BedrockAgentCoreApp()


def _decode_sub(token: str) -> str:
    """Extract 'sub' claim from JWT payload (base64-decoded, no signature check).
    Signature verification is handled by STS AssumeRoleWithWebIdentity — this
    helper only extracts the sub for S3 key prefix construction."""
    payload = token.split(".")[1]
    payload += "=" * (4 - len(payload) % 4)
    return json.loads(base64.b64decode(payload))["sub"]


def _get_scoped_s3(id_token: str):
    creds = boto3.client("sts").assume_role_with_web_identity(
        RoleArn=os.environ["S3_ROLE_ARN"],
        RoleSessionName="agent-session",
        WebIdentityToken=id_token,
        DurationSeconds=900,
    )["Credentials"]
    return boto3.client(
        "s3",
        aws_access_key_id=creds["AccessKeyId"],
        aws_secret_access_key=creds["SecretAccessKey"],
        aws_session_token=creds["SessionToken"],
    )


BUCKET = os.environ["BUCKET_NAME"]


@app.entrypoint
def handler(payload, context: RequestContext):
    headers = context.request_headers or {}
    id_token = (headers.get("Authorization") or "").removeprefix("Bearer ").strip()
    if not id_token:
        return json.dumps({"error": "Missing Authorization header"})

    sub = _decode_sub(id_token)
    s3 = _get_scoped_s3(id_token)
    action = payload.get("action")
    key = payload.get("key")

    try:
        if action == "put":
            s3.put_object(Bucket=BUCKET, Key=f"{sub}/{key}", Body=payload.get("content", "").encode())
            return json.dumps({"ok": True, "key": f"{sub}/{key}"})

        elif action == "get":
            body = s3.get_object(Bucket=BUCKET, Key=f"{sub}/{key}")["Body"].read()
            return json.dumps({"ok": True, "content": body.decode()})

        elif action == "list":
            resp = s3.list_objects_v2(Bucket=BUCKET, Prefix=f"{sub}/")
            files = [o["Key"] for o in resp.get("Contents", [])]
            return json.dumps({"ok": True, "files": files})

        elif action == "get_raw":
            # Intentionally insecure at the app level — no path validation.
            # This proves that IAM policy (${issuer:sub}) enforces isolation,
            # not application code. Cross-user access will be denied by AWS.
            full_key = payload.get("full_key")
            body = s3.get_object(Bucket=BUCKET, Key=full_key)["Body"].read()
            return json.dumps({"ok": True, "content": body.decode()})

        else:
            return json.dumps({"error": "action must be: put | get | list | get_raw"})

    except Exception as e:
        return json.dumps({"ok": False, "error": str(e)})


app.run()
