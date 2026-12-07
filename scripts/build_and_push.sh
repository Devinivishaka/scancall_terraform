#!/usr/bin/env bash
set -eo pipefail

ENVIRONMENT="${ENV:-prod}"
if [ -n "${AWS_REGION:-}" ]; then
  REGION="${AWS_REGION}"
elif [ "${ENVIRONMENT}" == "prod" ]; then
  REGION="eu-west-2"
else
  REGION="eu-west-1"
fi
REDEPLOY="${REDEPLOY:-true}"

echo "=========================================================="
echo " ScanCall: Build & Push Microservices to AWS ECR [${ENVIRONMENT}]"
echo "=========================================================="

ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
if [ -n "${EXPECTED_AWS_ACCOUNT_ID:-}" ] && [ "${ACCOUNT_ID}" != "${EXPECTED_AWS_ACCOUNT_ID}" ]; then
  echo "ERROR: Authenticated AWS account (${ACCOUNT_ID}) does not match EXPECTED_AWS_ACCOUNT_ID (${EXPECTED_AWS_ACCOUNT_ID}). Aborting!"
  exit 1
fi

ECR_REGISTRY="${ACCOUNT_ID}.dkr.ecr.${REGION}.amazonaws.com"
TIMESTAMP=$(date +%Y%m%d-%H%M%S)

echo "[✓] AWS Account: ${ACCOUNT_ID} in Region: ${REGION}"

# Authenticate Docker to ECR
echo "--> Authenticating Docker with ECR..."
aws ecr get-login-password --region "${REGION}" | docker login --username AWS --password-stdin "${ECR_REGISTRY}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../.." && pwd)"

SERVICES=(
  "api-gateway:scancall_api_gateway"
  "core-service:scancall_backend_phase1"
  "call-service:scancall-call-service"
)

resolve_repo_name() {
  local svc="$1"
  if [ "${ENVIRONMENT}" == "dev" ]; then
    echo "scancall/${svc}"
  elif [ "${ENVIRONMENT}" == "prod" ]; then
    echo "scancall-${svc}-prod"
  else
    echo "scancall/${svc}-${ENVIRONMENT}"
  fi
}

for entry in "${SERVICES[@]}"; do
  IFS=":" read -r NAME FOLDER <<< "${entry}"
  REPO_NAME="$(resolve_repo_name "${NAME}")"

  if [ "${ENVIRONMENT}" == "prod" ]; then
    case "${REPO_NAME}" in scancall-*) ;; *) echo "ERROR: Prod ECR repo must start with 'scancall-'"; exit 1 ;; esac
  fi

  echo "=========================================================="
  echo " Building & Pushing: ${REPO_NAME}"
  echo "=========================================================="

  LATEST_TAG="${ECR_REGISTRY}/${REPO_NAME}:latest"
  VERSION_TAG="${ECR_REGISTRY}/${REPO_NAME}:${TIMESTAMP}"

  docker build -t "${LATEST_TAG}" -t "${VERSION_TAG}" -f "${ROOT_DIR}/${FOLDER}/Dockerfile" "${ROOT_DIR}/${FOLDER}"

  echo "Pushing ${LATEST_TAG}..."
  docker push "${LATEST_TAG}"

  echo "Pushing ${VERSION_TAG}..."
  docker push "${VERSION_TAG}"

  echo "[✓] Successfully pushed ${REPO_NAME}"
done

if [ "${REDEPLOY}" = "true" ]; then
  echo "--> Triggering ECS Service force new deployments..."
  CLUSTER="scancall-cluster-${ENVIRONMENT}"
  for entry in "${SERVICES[@]}"; do
    IFS=":" read -r NAME FOLDER <<< "${entry}"
    SERVICE="scancall-${NAME}-${ENVIRONMENT}"
    if [ "${ENVIRONMENT}" == "prod" ]; then
      case "${CLUSTER}" in scancall-*) ;; *) echo "ERROR: Prod cluster must start with 'scancall-'"; exit 1 ;; esac
      case "${SERVICE}" in scancall-*) ;; *) echo "ERROR: Prod service must start with 'scancall-'"; exit 1 ;; esac
    fi
    echo "Updating ECS service ${SERVICE} on cluster ${CLUSTER}..."
    aws ecs update-service --cluster "${CLUSTER}" --service "${SERVICE}" --force-new-deployment --region "${REGION}" > /dev/null
  done
  echo "[✓] All ECS services signaled for new deployment!"
fi

echo "=========================================================="
echo " ALL SERVICES SUCCESSFULLY BUILT & DEPLOYED!"
echo "=========================================================="
