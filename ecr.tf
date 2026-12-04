# ECR Repositories — one per microservice
# Production strictly uses the 'scancall-' prefix (scancall-<service>-prod)
# for complete isolation alongside SoftKey in the production AWS account.
# Non-prod preserves legacy naming (scancall/<service> for dev, scancall/<service>-<env> for qa/staging).
locals {
  ecr_repo_names = {
    for svc in local.service_names : svc => (
      local.is_prod ? "${var.project_name}-${svc}-${var.environment}" : (
        local.is_dev ? "${var.project_name}/${svc}" : "${var.project_name}/${svc}-${var.environment}"
      )
    )
  }
}

resource "aws_ecr_repository" "services" {
  for_each             = toset(local.service_names)
  name                 = local.ecr_repo_names[each.key]
  image_tag_mutability = "MUTABLE"
  force_delete         = !local.is_prod

  image_scanning_configuration {
    scan_on_push = true
  }

  tags = {
    Name    = local.ecr_repo_names[each.key]
    Service = each.key
  }
}

# ECR Lifecycle Policy — cleanup old images to reduce storage costs
resource "aws_ecr_lifecycle_policy" "services" {
  for_each   = aws_ecr_repository.services
  repository = each.value.name

  policy = jsonencode({
    rules = [
      {
        rulePriority = 1
        description  = "Remove untagged images older than 7 days"
        selection = {
          tagStatus   = "untagged"
          countType   = "sinceImagePushed"
          countUnit   = "days"
          countNumber = 7
        }
        action = { type = "expire" }
      },
      {
        rulePriority = 2
        description  = "Keep only the last 10 tagged images"
        selection = {
          tagStatus     = "tagged"
          tagPrefixList = ["v", "latest"]
          countType     = "imageCountMoreThan"
          countNumber   = 10
        }
        action = { type = "expire" }
      }
    ]
  })
}
