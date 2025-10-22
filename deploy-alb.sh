#!/bin/bash

# Envoy + ALB Deployment Script
# This script deploys Envoy proxy behind Amazon ALB

set -e

# Configuration
REGION="us-east-1"
CLUSTER_NAME="envoy-cluster"
SERVICE_NAME="envoy-service"
TASK_DEFINITION="envoy-proxy"

echo "🚀 Starting Envoy + ALB deployment..."

# Check prerequisites
echo "📋 Checking prerequisites..."

if ! command -v aws &> /dev/null; then
    echo "❌ AWS CLI not found. Please install AWS CLI."
    exit 1
fi

if ! command -v docker &> /dev/null; then
    echo "❌ Docker not found. Please install Docker."
    exit 1
fi

if ! command -v terraform &> /dev/null; then
    echo "❌ Terraform not found. Please install Terraform."
    exit 1
fi

echo "✅ Prerequisites check passed"

# Deploy infrastructure with Terraform
echo "🏗️  Deploying infrastructure with Terraform..."

cd terraform
terraform init
terraform plan
terraform apply -auto-approve

# Get outputs
ALB_DNS=$(terraform output -raw alb_dns_name)
VPC_ID=$(terraform output -raw vpc_id)
PUBLIC_SUBNETS=$(terraform output -json public_subnet_ids | jq -r '.[]' | tr '\n' ',' | sed 's/,$//')
PRIVATE_SUBNETS=$(terraform output -json private_subnet_ids | jq -r '.[]' | tr '\n' ',' | sed 's/,$//')

echo "📊 Infrastructure deployed:"
echo "   ALB DNS: $ALB_DNS"
echo "   VPC ID: $VPC_ID"
echo "   Public Subnets: $PUBLIC_SUBNETS"
echo "   Private Subnets: $PRIVATE_SUBNETS"

cd ..

# Build and push Docker images (if using ECR)
echo "🐳 Building Docker images..."

# Create ECR repository
aws ecr create-repository --repository-name envoy-proxy --region $REGION 2>/dev/null || echo "Repository already exists"

# Get ECR login token
aws ecr get-login-password --region $REGION | docker login --username AWS --password-stdin $(aws sts get-caller-identity --query Account --output text).dkr.ecr.$REGION.amazonaws.com

# Build and push Envoy image
ECR_URI=$(aws sts get-caller-identity --query Account --output text).dkr.ecr.$REGION.amazonaws.com/envoy-proxy

# Create custom Envoy image with your config
cat > Dockerfile.envoy << EOF
FROM envoyproxy/envoy:v1.32.0
COPY envoy-alb.yaml /etc/envoy/envoy.yaml
EXPOSE 8081 9901
EOF

docker build -f Dockerfile.envoy -t envoy-custom .
docker tag envoy-custom:latest $ECR_URI:latest
docker push $ECR_URI:latest

# Update ECS service with new image
echo "🔄 Updating ECS service..."

aws ecs update-service \
    --cluster $CLUSTER_NAME \
    --service $SERVICE_NAME \
    --force-new-deployment \
    --region $REGION

# Wait for service to stabilize
echo "⏳ Waiting for service to stabilize..."
aws ecs wait services-stable \
    --cluster $CLUSTER_NAME \
    --services $SERVICE_NAME \
    --region $REGION

# Get ALB target health
echo "🏥 Checking ALB target health..."
TARGET_GROUP_ARN=$(aws elbv2 describe-target-groups --names envoy-targets --query 'TargetGroups[0].TargetGroupArn' --output text --region $REGION)

aws elbv2 describe-target-health \
    --target-group-arn $TARGET_GROUP_ARN \
    --region $REGION

# Test endpoints
echo "🧪 Testing endpoints..."

echo "Testing health check:"
curl -f http://$ALB_DNS/health || echo "❌ Health check failed"

echo "Testing admin interface:"
curl -f http://$ALB_DNS:9901/stats || echo "❌ Admin interface not accessible"

echo "🎉 Deployment completed!"
echo ""
echo "📋 Summary:"
echo "   ALB URL: http://$ALB_DNS"
echo "   Health Check: http://$ALB_DNS/health"
echo "   Admin Interface: http://$ALB_DNS:9901"
echo ""
echo "🔧 Next steps:"
echo "   1. Configure your domain name to point to the ALB"
echo "   2. Set up SSL certificate for HTTPS"
echo "   3. Configure monitoring and alerting"
echo "   4. Test JWT authentication with your Zitadel setup"
