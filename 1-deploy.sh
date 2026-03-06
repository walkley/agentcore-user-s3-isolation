#!/usr/bin/env bash
# Full deployment: infra (CFN) + agent (starter toolkit)
# Usage: ./1-deploy.sh [REGION]
set -euo pipefail

REGION="${1:-us-east-1}"
STACK_NAME="agentcore-s3-isolation"
PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$PROJECT_DIR"

get_output() {
  aws cloudformation describe-stacks \
    --stack-name "$STACK_NAME" --region "$REGION" \
    --query "Stacks[0].Outputs[?OutputKey=='$1'].OutputValue" --output text
}

echo "=== Step 1: Deploy infrastructure (Cognito, S3, IAM) ==="
aws cloudformation deploy \
  --template-file template.yaml \
  --stack-name "$STACK_NAME" \
  --capabilities CAPABILITY_NAMED_IAM \
  --region "$REGION"

ROLE_ARN=$(get_output RuntimeExecutionRoleArn)
S3_ROLE_ARN=$(get_output S3AccessRoleArn)
BUCKET_NAME=$(get_output BucketName)
USER_POOL_ID=$(get_output UserPoolId)
CLIENT_ID=$(get_output UserPoolClientId)
OIDC_ISSUER=$(get_output OIDCIssuer)
DISCOVERY_URL="https://${OIDC_ISSUER}/.well-known/openid-configuration"

echo ""
echo "=== Step 2: Configure and deploy agent ==="
uv run agentcore configure \
  --entrypoint agent.py \
  --name s3_isolation_agent \
  --execution-role "$ROLE_ARN" \
  --authorizer-config "{\"customJWTAuthorizer\":{\"discoveryUrl\":\"$DISCOVERY_URL\",\"allowedAudience\":[\"$CLIENT_ID\"]}}" \
  --request-header-allowlist "Authorization" \
  --disable-memory \
  --disable-otel \
  --region "$REGION" \
  --non-interactive

uv run agentcore deploy \
  --env "S3_ROLE_ARN=$S3_ROLE_ARN" \
  --env "BUCKET_NAME=$BUCKET_NAME"

echo ""
echo "=== Step 3: Create test users ==="
for user in alice bob; do
  PASS="$(echo "$user" | awk '{print toupper(substr($0,1,1)) substr($0,2)}')Pass123!"
  EMAIL="${user}@example.com"
  echo "Creating $user ($EMAIL / $PASS)"
  aws cognito-idp admin-create-user \
    --user-pool-id "$USER_POOL_ID" --username "$EMAIL" \
    --user-attributes Name=email,Value="$EMAIL" Name=email_verified,Value=true \
    --temporary-password "Temp1234!" --message-action SUPPRESS \
    --region "$REGION" 2>/dev/null || echo "  (already exists)"
  aws cognito-idp admin-set-user-password \
    --user-pool-id "$USER_POOL_ID" --username "$EMAIL" \
    --password "$PASS" --permanent --region "$REGION"
done

echo ""
echo "=== Done ==="
echo "User Pool ID:  $USER_POOL_ID"
echo "Client ID:     $CLIENT_ID"
echo "Bucket:        $BUCKET_NAME"
