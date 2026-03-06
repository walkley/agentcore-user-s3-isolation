# Per-User S3 Isolation with Amazon Bedrock AgentCore

When multiple users share the same AI agent, a common challenge is ensuring that each user's data remains private. If the agent has broad S3 access, agent-generated code or user-uploaded malicious code could read or modify another user's files. The default AgentCore Runtime execution role is shared across all sessions, so it cannot restrict S3 access to different prefixes on a per-user basis.

This sample solves that problem using OIDC Web Identity Federation. Instead of relying on application-level checks (which the agent code could bypass), it delegates access control entirely to IAM. Each user authenticates via Cognito, and the agent exchanges the user's ID token for temporary credentials that are scoped — by IAM policy — to only that user's S3 prefix (`s3://bucket/<user-sub>/*`). The AgentCore Runtime execution role itself has zero S3 permissions, so there is no way to bypass the federation path.

## Architecture

```
User ──► Cognito (OIDC) ──► ID Token (sub claim)
                                  │
                                  ▼
              AgentCore Runtime (agent.py)
                                  │
                  AssumeRoleWithWebIdentity
                                  │
                                  ▼
                STS ──► Scoped credentials
                            │
                            ▼
                  S3: s3://bucket/<user-sub>/*
```

1. User authenticates with Cognito and receives an ID token containing a `sub` claim.
2. The agent calls `AssumeRoleWithWebIdentity` with the ID token. This API does not require IAM permissions on the caller — STS validates the JWT against the target role's trust policy directly.
3. STS returns temporary credentials scoped to `s3://bucket/<user-sub>/*` via the IAM policy variable `${issuer:sub}`.
4. The AgentCore Runtime execution role has no S3 permissions, so there is no way to bypass the federation path.

## AWS Services Used

- [Amazon Bedrock AgentCore](https://docs.aws.amazon.com/bedrock/latest/userguide/agentcore.html) — Agent runtime
- [Amazon Cognito](https://docs.aws.amazon.com/cognito/) — OIDC identity provider
- [AWS IAM](https://docs.aws.amazon.com/iam/) — OIDC provider, roles, and per-user S3 policy
- [Amazon S3](https://docs.aws.amazon.com/s3/) — Per-user data storage
- [AWS STS](https://docs.aws.amazon.com/STS/latest/APIReference/) — Web identity federation

## Prerequisites

- Python 3.10+
- [uv](https://docs.astral.sh/uv/) (Python package manager)
- [AWS CLI](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html) configured with credentials that can create IAM roles, Cognito user pools, S3 buckets, and CloudFormation stacks
- The [Bedrock AgentCore starter toolkit](https://docs.aws.amazon.com/bedrock/latest/userguide/agentcore-starter-toolkit.html) (`bedrock-agentcore-starter-toolkit`) is installed automatically by `uv sync`

## Getting Started

```bash
# Install dependencies
uv sync

# Deploy infrastructure, agent, and create test users
./1-deploy.sh us-east-1

# Run isolation tests
./2-test.sh us-east-1
```

## Test Scenarios

| # | Test | Action | Expected |
|---|------|--------|----------|
| 1 | Alice writes a file | `put` | ✅ Success |
| 2 | Bob writes a file | `put` | ✅ Success |
| 3 | Alice reads her own file | `get` | ✅ Success |
| 4 | Alice lists her files | `list` | ✅ Only her files |
| 5 | Alice reads Bob's file | `get_raw` | ❌ AccessDenied |
| 6 | Bob reads Alice's file | `get_raw` | ❌ AccessDenied |

Tests 1–4 use `put`, `get`, and `list` actions that automatically scope S3 keys to the caller's `sub`. Tests 5–6 use `get_raw`, which intentionally skips application-level path validation and passes an arbitrary S3 key. This proves that IAM policy with `${issuer:sub}` enforces isolation at the AWS level, regardless of what the agent code does.

## Cleanup

```bash
./3-cleanup.sh us-east-1
```

## Project Structure

```
├── agent.py                # Agent code (deployed to AgentCore Runtime)
├── template.yaml           # CloudFormation template (Cognito, S3, IAM)
├── pyproject.toml          # Python project config (uv)
├── 1-deploy.sh             # Deploy infrastructure, agent, and test users
├── 2-test.sh               # Verify per-user S3 isolation
└── 3-cleanup.sh            # Tear down all AWS resources
```

## Security

See [CONTRIBUTING](CONTRIBUTING.md#security-issue-notifications) for more information.

## License

This library is licensed under the MIT-0 License. See the [LICENSE](LICENSE) file.
