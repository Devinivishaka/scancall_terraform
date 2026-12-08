terraform {
  required_version = ">= 1.5.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.30"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
    tls = {
      source  = "hashicorp/tls"
      version = "~> 4.0"
    }
    local = {
      source  = "hashicorp/local"
      version = "~> 2.5"
    }
  }

  # Uncomment and configure to use an S3 remote backend for isolated per-env state
  # IMPORTANT: Do NOT share local terraform.tfstate between dev and prod!
  # Initialize prod with: terraform init -reconfigure -backend-config=backend-prod.hcl
  # backend "s3" {
  #   bucket         = "scancall-terraform-state-prod-<PROD_ACCOUNT_ID>"
  #   key            = "scancall/prod/terraform.tfstate"
  #   region         = "eu-west-2"
  #   dynamodb_table = "scancall-terraform-locks-prod"
  #   encrypt        = true
  # }
}

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project     = "ScanCall"
      Environment = var.environment
      ManagedBy   = "Terraform"
    }
  }
}

# Untagged provider alias for resources where IAM/ServiceDiscovery Tag* actions are restricted
provider "aws" {
  alias  = "no_tags"
  region = var.aws_region
}

data "aws_caller_identity" "current" {}
data "aws_region" "current" {}
data "aws_availability_zones" "available" {
  state = "available"
}

# ---------------------------------------------------------------------------
# Locals: environment-aware sizing and shared service names
# ---------------------------------------------------------------------------
locals {
  service_names = ["api-gateway", "core-service", "call-service"]

  is_dev     = var.environment == "dev"
  is_qa      = var.environment == "qa"
  is_staging = var.environment == "staging"
  is_prod    = var.environment == "prod"

  # ECS desired task counts per environment
  desired_count = {
    dev     = 1
    qa      = 1
    staging = 1
    prod    = 1
  }

  # ECS CPU per environment (256 = 0.25 vCPU, 512 = 0.5 vCPU, 1024 = 1 vCPU)
  ecs_cpu = {
    dev     = { api_gateway = 256, core_service = 512, call_service = 512 }
    qa      = { api_gateway = 256, core_service = 512, call_service = 512 }
    staging = { api_gateway = 256, core_service = 512, call_service = 512 }
    prod    = { api_gateway = 512, core_service = 1024, call_service = 1024 }
  }

  # ECS Memory per environment (MB)
  ecs_memory = {
    dev     = { api_gateway = 512, core_service = 1024, call_service = 1024 }
    qa      = { api_gateway = 512, core_service = 1024, call_service = 1024 }
    staging = { api_gateway = 512, core_service = 1024, call_service = 1024 }
    prod    = { api_gateway = 1024, core_service = 2048, call_service = 2048 }
  }

  # Standard RDS instance class per environment
  rds_instance_class = {
    dev     = "db.t4g.micro"
    qa      = "db.t4g.micro"
    staging = "db.t4g.small"
    prod    = "db.t3.medium"
  }

  # LiveKit EC2 instance type per environment
  livekit_instance_type = {
    dev     = "t3.small"
    qa      = "t3.small"
    staging = "t3.medium"
    prod    = "t3.medium"
  }
}
