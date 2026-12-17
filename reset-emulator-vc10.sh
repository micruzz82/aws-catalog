#!/usr/bin/env bash
set -euo pipefail

export AWS_CA_BUNDLE="$HOME/.aws/emulator/9297/ca.pem"
export SSL_CERT_FILE="$HOME/.aws/emulator/9297/ca.pem"
EP="--endpoint-url=https://127.0.0.1:9297"

echo "=== 1. Resetting S3 state bucket (tf-vpc-state) & DynamoDB lock table (tf-vpc-locks) on aws-emulator (9297) ==="
AWS_ACCESS_KEY_ID=111111111111 AWS_SECRET_ACCESS_KEY=test AWS_DEFAULT_REGION=us-east-1 \
  aws $EP s3 rb s3://tf-vpc-state --force 2>/dev/null || true
for R in us-west-2 us-east-1 eu-central-1 eu-west-1; do
  AWS_ACCESS_KEY_ID=111111111111 AWS_SECRET_ACCESS_KEY=test AWS_DEFAULT_REGION=$R \
    aws $EP dynamodb delete-table --table-name tf-vpc-locks >/dev/null 2>&1 || true
done
sleep 1

AWS_ACCESS_KEY_ID=111111111111 AWS_SECRET_ACCESS_KEY=test AWS_DEFAULT_REGION=us-east-1 \
  aws $EP s3 mb s3://tf-vpc-state 2>/dev/null || true
for R in us-west-2 us-east-1 eu-central-1 eu-west-1; do
  AWS_ACCESS_KEY_ID=111111111111 AWS_SECRET_ACCESS_KEY=test AWS_DEFAULT_REGION=$R \
    aws $EP dynamodb create-table \
      --table-name tf-vpc-locks \
      --attribute-definitions AttributeName=LockID,AttributeType=S \
      --key-schema AttributeName=LockID,KeyType=HASH \
      --billing-mode PAY_PER_REQUEST >/dev/null 2>&1 || true
done

echo "=== 2. Cleaning up any /net/* SSM parameters on aws-emulator (9297) ==="
for ACCT in 333333333333 444444444444 555555555555; do
  for REG in us-west-2 us-east-1 eu-central-1 eu-west-1 ap-southeast-1; do
    PARAMS=$(AWS_ACCESS_KEY_ID=$ACCT AWS_SECRET_ACCESS_KEY=test AWS_DEFAULT_REGION=$REG \
      aws $EP ssm get-parameters-by-path --path "/net" --recursive \
      --query 'Parameters[*].Name' --output text 2>/dev/null || true)
    for P in $PARAMS; do
      AWS_ACCESS_KEY_ID=$ACCT AWS_SECRET_ACCESS_KEY=test AWS_DEFAULT_REGION=$REG \
        aws $EP ssm delete-parameter --name "$P" >/dev/null 2>&1 || true
    done
  done
done

echo "=== 3. Bootstrapping S3 ledger on aws-emulator (9297) ==="
shopt -s globstar
TMP=$(mktemp -d)
mkdir -p "$TMP/ledger/adopt"
echo '{"mode":"brownfield","initialised_at":"2026-01-01T00:00:00Z","by":"bootstrap"}' > "$TMP/ledger/_meta.json"
for f in /home/viper/aws-network-catalog-vc10/catalog/**/*.tfvars.json; do
  [ -f "$f" ] || continue
  id=$(grep -m1 '"id"' "$f" | cut -d'"' -f4)
  slug=${id//\//.}
  read -r h dh < <(PYTHONPATH=/home/viper/aws-network-catalog-vc10 python3 -c "from netplat.catalog import Catalog; from netplat.detect import input_hash, descriptor_hash; c=Catalog.load('/home/viper/aws-network-catalog-vc10'); u=c.units['$id']; print(input_hash(c, u), descriptor_hash(c, u))")
  echo "{\"id\":\"$id\",\"input_hash\":\"$h\",\"descriptor_hash\":\"$dh\",\"summary\":{},\"at\":\"2026-01-01T00:00:00Z\"}" > "$TMP/ledger/adopt/${slug}.json"
done
AWS_ACCESS_KEY_ID=111111111111 AWS_SECRET_ACCESS_KEY=test AWS_DEFAULT_REGION=us-east-1 \
  aws $EP s3 cp "$TMP/ledger/" s3://tf-vpc-state/ledger/ --recursive >/dev/null
rm -rf "$TMP"
echo "aws-emulator (9297) S3 backend, DynamoDB locks, and ledger bootstrapped!"
