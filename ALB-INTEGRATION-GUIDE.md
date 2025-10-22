# Envoy Proxy + Amazon ALB Integration Guide

## Architecture Overview

```
Internet → ALB → Envoy Proxy → Backend Services
```

## Prerequisites

- AWS CLI configured
- Docker and Docker Compose
- Envoy proxy knowledge
- Basic AWS networking understanding

## Step 1: Deploy Envoy on AWS

### Option A: Amazon ECS with Fargate (Recommended)

1. **Create ECS Cluster:**
```bash
aws ecs create-cluster --cluster-name envoy-cluster
```

2. **Create Task Definition:**
```json
{
  "family": "envoy-proxy",
  "networkMode": "awsvpc",
  "requiresCompatibilities": ["FARGATE"],
  "cpu": "256",
  "memory": "512",
  "executionRoleArn": "arn:aws:iam::ACCOUNT:role/ecsTaskExecutionRole",
  "containerDefinitions": [
    {
      "name": "envoy",
      "image": "envoyproxy/envoy:v1.32.0",
      "portMappings": [
        {
          "containerPort": 8081,
          "protocol": "tcp"
        },
        {
          "containerPort": 9901,
          "protocol": "tcp"
        }
      ],
      "environment": [
        {
          "name": "ENVOY_CONFIG",
          "value": "/etc/envoy/envoy.yaml"
        }
      ],
      "logConfiguration": {
        "logDriver": "awslogs",
        "options": {
          "awslogs-group": "/ecs/envoy-proxy",
          "awslogs-region": "us-east-1",
          "awslogs-stream-prefix": "ecs"
        }
      }
    }
  ]
}
```

### Option B: Amazon EC2

1. **Launch EC2 Instance:**
```bash
aws ec2 run-instances \
  --image-id ami-0c02fb55956c7d316 \
  --instance-type t3.micro \
  --key-name your-key-pair \
  --security-group-ids sg-12345 \
  --subnet-id subnet-12345
```

2. **Install Docker and Deploy:**
```bash
# On EC2 instance
sudo yum update -y
sudo yum install -y docker
sudo systemctl start docker
sudo systemctl enable docker

# Clone your repository and deploy
git clone <your-repo>
cd zitadel_envoy
docker-compose -f docker-compose-alb.yml up -d
```

## Step 2: Configure Amazon ALB

### Create Application Load Balancer

```bash
# Create ALB
aws elbv2 create-load-balancer \
  --name envoy-alb \
  --subnets subnet-12345 subnet-67890 \
  --security-groups sg-12345 \
  --scheme internet-facing \
  --type application \
  --ip-address-type ipv4
```

### Create Target Group

```bash
# Create Target Group for Envoy
aws elbv2 create-target-group \
  --name envoy-targets \
  --protocol HTTP \
  --port 8081 \
  --vpc-id vpc-12345 \
  --target-type ip \
  --health-check-path /health \
  --health-check-interval-seconds 30 \
  --health-check-timeout-seconds 5 \
  --healthy-threshold-count 2 \
  --unhealthy-threshold-count 3
```

### Register Targets

```bash
# Register ECS tasks or EC2 instances
aws elbv2 register-targets \
  --target-group-arn arn:aws:elasticloadbalancing:region:account:targetgroup/envoy-targets/1234567890123456 \
  --targets Id=10.0.1.100,Port=8081 Id=10.0.2.100,Port=8081
```

### Create Listener

```bash
# Create HTTP listener
aws elbv2 create-listener \
  --load-balancer-arn arn:aws:elasticloadbalancing:region:account:loadbalancer/app/envoy-alb/1234567890123456 \
  --protocol HTTP \
  --port 80 \
  --default-actions Type=forward,TargetGroupArn=arn:aws:elasticloadbalancing:region:account:targetgroup/envoy-targets/1234567890123456
```

## Step 3: Security Groups

### ALB Security Group
```bash
# Allow HTTP/HTTPS from internet
aws ec2 authorize-security-group-ingress \
  --group-id sg-alb \
  --protocol tcp \
  --port 80 \
  --cidr 0.0.0.0/0

aws ec2 authorize-security-group-ingress \
  --group-id sg-alb \
  --protocol tcp \
  --port 443 \
  --cidr 0.0.0.0/0
```

### Envoy Security Group
```bash
# Allow traffic from ALB
aws ec2 authorize-security-group-ingress \
  --group-id sg-envoy \
  --protocol tcp \
  --port 8081 \
  --source-group sg-alb

# Allow admin access (restrict to your IP)
aws ec2 authorize-security-group-ingress \
  --group-id sg-envoy \
  --protocol tcp \
  --port 9901 \
  --cidr YOUR_IP/32
```

## Step 4: Health Checks

### ALB Health Check Configuration
- **Path:** `/health`
- **Port:** `8081`
- **Protocol:** `HTTP`
- **Interval:** `30 seconds`
- **Timeout:** `5 seconds`
- **Healthy Threshold:** `2`
- **Unhealthy Threshold:** `3`

### Envoy Health Check Endpoint
The `/health` endpoint returns `200 OK` without JWT authentication, allowing ALB to perform health checks.

## Step 5: Monitoring and Logging

### CloudWatch Logs
```bash
# Create log group for Envoy
aws logs create-log-group \
  --log-group-name /ecs/envoy-proxy \
  --region us-east-1
```

### Envoy Admin Interface
Access Envoy admin at `http://ENVOY_IP:9901` for:
- Cluster status
- Listener status
- Statistics
- Configuration dump

## Step 6: SSL/TLS Termination

### Option A: ALB SSL Termination (Recommended)
```bash
# Create HTTPS listener with SSL certificate
aws elbv2 create-listener \
  --load-balancer-arn arn:aws:elasticloadbalancing:region:account:loadbalancer/app/envoy-alb/1234567890123456 \
  --protocol HTTPS \
  --port 443 \
  --certificates CertificateArn=arn:aws:acm:region:account:certificate/cert-id \
  --default-actions Type=forward,TargetGroupArn=arn:aws:elasticloadbalancing:region:account:targetgroup/envoy-targets/1234567890123456
```

### Option B: Envoy SSL Termination
Add TLS configuration to your Envoy listener:

```yaml
transport_socket:
  name: envoy.transport_sockets.tls
  typed_config:
    "@type": type.googleapis.com/envoy.extensions.transport_sockets.tls.v3.DownstreamTlsContext
    common_tls_context:
      tls_certificates:
        - certificate_chain:
            filename: /etc/ssl/certs/cert.pem
          private_key:
            filename: /etc/ssl/private/key.pem
```

## Step 7: Testing

### Test Health Check
```bash
curl http://ALB_DNS_NAME/health
```

### Test JWT Authentication
```bash
# Without token (should return 401)
curl http://ALB_DNS_NAME/

# With valid JWT token
curl -H "Authorization: Bearer YOUR_JWT_TOKEN" http://ALB_DNS_NAME/
```

## Troubleshooting

### Common Issues

1. **Health Check Failures**
   - Verify `/health` endpoint is accessible
   - Check security group rules
   - Ensure Envoy is listening on correct port

2. **JWT Authentication Issues**
   - Verify Zitadel configuration
   - Check JWKS endpoint accessibility
   - Validate JWT token format

3. **ALB Target Health**
   - Check ALB target group health
   - Verify target registration
   - Review security group rules

### Debug Commands

```bash
# Check ALB target health
aws elbv2 describe-target-health \
  --target-group-arn arn:aws:elasticloadbalancing:region:account:targetgroup/envoy-targets/1234567890123456

# Check Envoy admin stats
curl http://ENVOY_IP:9901/stats

# Test connectivity
telnet ALB_DNS_NAME 80
```

## Best Practices

1. **Security**
   - Use VPC for network isolation
   - Implement proper security groups
   - Enable ALB access logs
   - Use HTTPS for production

2. **Performance**
   - Configure appropriate health check intervals
   - Use connection pooling
   - Monitor Envoy metrics
   - Implement circuit breakers

3. **Monitoring**
   - Set up CloudWatch alarms
   - Monitor ALB metrics
   - Track Envoy statistics
   - Implement distributed tracing

## Cost Optimization

1. **Use Spot Instances** for non-critical workloads
2. **Right-size instances** based on traffic patterns
3. **Enable ALB deletion protection** only when needed
4. **Monitor unused resources** and clean up regularly
