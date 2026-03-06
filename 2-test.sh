#!/usr/bin/env bash
# Test per-user S3 isolation.
# Usage: ./2-test.sh [REGION]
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

decode_sub() {
  python3 -c "import base64,json,sys;p=sys.argv[1].split('.')[1];p+='='*(4-len(p)%4);print(json.loads(base64.b64decode(p))['sub'])" "$1"
}

CLIENT_ID=$(get_output UserPoolClientId)

get_token() {
  aws cognito-idp initiate-auth \
    --client-id "$CLIENT_ID" --auth-flow USER_PASSWORD_AUTH \
    --auth-parameters "USERNAME=$1@example.com,PASSWORD=$2" \
    --region "$REGION" --query 'AuthenticationResult.IdToken' --output text
}

invoke() {
  local token=$1 body=$2
  uv run agentcore invoke -a s3_isolation_agent \
    --bearer-token "$token" \
    -s "test-$(python3 -c 'import uuid;print(uuid.uuid4())')" \
    "$body" 2>&1 | grep -A2 "Response:"
}

echo "=== Getting tokens ==="
ALICE_TOKEN=$(get_token alice "AlicePass123!")
BOB_TOKEN=$(get_token bob "BobPass123!")
ALICE_SUB=$(decode_sub "$ALICE_TOKEN")
BOB_SUB=$(decode_sub "$BOB_TOKEN")
echo "Alice sub: $ALICE_SUB"
echo "Bob sub:   $BOB_SUB"

echo ""
echo "=== Test 1: Alice writes a file ==="
invoke "$ALICE_TOKEN" '{"action":"put","key":"hello.txt","content":"alice data"}'

echo ""
echo "=== Test 2: Bob writes a file ==="
invoke "$BOB_TOKEN" '{"action":"put","key":"hello.txt","content":"bob data"}'

echo ""
echo "=== Test 3: Alice reads her own file (expect: alice data) ==="
invoke "$ALICE_TOKEN" '{"action":"get","key":"hello.txt"}'

echo ""
echo "=== Test 4: Alice lists her files (expect: only her files) ==="
invoke "$ALICE_TOKEN" '{"action":"list"}'

echo ""
echo "=== Test 5: Alice reads Bob's file (expect: AccessDenied) ==="
invoke "$ALICE_TOKEN" "{\"action\":\"get_raw\",\"full_key\":\"${BOB_SUB}/hello.txt\"}"

echo ""
echo "=== Test 6: Bob reads Alice's file (expect: AccessDenied) ==="
invoke "$BOB_TOKEN" "{\"action\":\"get_raw\",\"full_key\":\"${ALICE_SUB}/hello.txt\"}"

echo ""
echo "=== Tests 1-4 should succeed, Tests 5-6 should show AccessDenied ==="
