#!/usr/bin/env bash
# Clean up all AWS resources created by this project.
# Usage: ./3-cleanup.sh [REGION]
set -euo pipefail

REGION="${1:-us-east-1}"
STACK_NAME="agentcore-s3-isolation"
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)

echo "=== 1. Destroy AgentCore Runtime ==="
cd "$(dirname "$0")"
uv run agentcore destroy -a s3_isolation_agent 2>&1 || echo "  (skipped or already destroyed)"

echo ""
echo "=== 2. Empty data bucket ==="
BUCKET=$(aws cloudformation describe-stacks \
  --stack-name "$STACK_NAME" --region "$REGION" \
  --query "Stacks[0].Outputs[?OutputKey=='BucketName'].OutputValue" --output text 2>/dev/null)
if [ -n "$BUCKET" ] && [ "$BUCKET" != "None" ]; then
  aws s3 rm "s3://${BUCKET}" --recursive --region "$REGION" 2>/dev/null || echo "  (bucket empty)"
else
  echo "  (bucket not found or stack already deleted)"
fi

echo ""
echo "=== 3. Delete CloudFormation stack ==="
aws cloudformation delete-stack --stack-name "$STACK_NAME" --region "$REGION" 2>/dev/null || true
echo "  Stack deletion initiated (check console for progress)"

echo ""
echo "=== 4. Clean up toolkit S3 bucket ==="
TOOLKIT_BUCKET="bedrock-agentcore-codebuild-sources-${ACCOUNT_ID}-${REGION}"
aws s3 rm "s3://${TOOLKIT_BUCKET}" --recursive --region "$REGION" 2>/dev/null || true
aws s3 rb "s3://${TOOLKIT_BUCKET}" --region "$REGION" 2>/dev/null || echo "  (bucket not found)"

echo ""
echo "=== 5. Clean up local files ==="
rm -f .bedrock_agentcore.yaml
rm -rf .bedrock_agentcore __pycache__

echo ""
echo "Done. CloudFormation stack deletion may take a few minutes."
echo "Check: aws cloudformation describe-stacks --stack-name $STACK_NAME --region $REGION --query 'Stacks[0].StackStatus'"
