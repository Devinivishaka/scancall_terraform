<#
.SYNOPSIS
    Builds Docker images for ScanCall microservices and pushes them to AWS ECR.
.DESCRIPTION
    1. Obtains AWS Account ID (optionally validates against ExpectedAccountId) and ECR login credentials.
    2. Resolves environment-scoped ECR repository names:
       - prod: scancall-<service>-prod (strict 'scancall-' prefix for isolation alongside SoftKey)
       - dev:  scancall/<service>
       - qa/staging: scancall/<service>-<env>
    3. Builds Docker images, tags with 'latest' and timestamp, and pushes to ECR.
    4. Optionally triggers ECS service force-new-deployment on scancall-cluster-<env>.
#>

[CmdletBinding()]
param (
    [string]$Region = "eu-west-1",
    [string]$Environment = "prod",
    [string]$ExpectedAccountId = "",
    [switch]$RedeployECS = $true
)

$ErrorActionPreference = "Stop"

Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host " ScanCall: Build & Push Microservices to AWS ECR [$Environment]" -ForegroundColor Cyan
Write-Host "==========================================================" -ForegroundColor Cyan

# 1. Check AWS CLI and Docker
try {
    $callerIdentity = aws sts get-caller-identity --output json | ConvertFrom-Json
    $accountId = $callerIdentity.Account
    if ($ExpectedAccountId -and $accountId -ne $ExpectedAccountId) {
        Write-Error "Authenticated AWS account ($accountId) does not match ExpectedAccountId ($ExpectedAccountId). Aborting!"
        exit 1
    }
    Write-Host "[✓] AWS Account: $accountId in Region: $Region" -ForegroundColor Green
} catch {
    Write-Error "Failed to execute 'aws sts get-caller-identity'. Please configure AWS credentials (aws configure)."
    exit 1
}

try {
    docker version | Out-Null
    Write-Host "[✓] Docker is running." -ForegroundColor Green
} catch {
    Write-Error "Docker is not running. Please start Docker Desktop and retry."
    exit 1
}

$ecrRegistry = "$accountId.dkr.ecr.$Region.amazonaws.com"
$timestamp = Get-Date -Format "yyyyMMdd-HHmmss"

# 2. Authenticate Docker with ECR
Write-Host "`n--> Authenticating Docker with ECR registry ($ecrRegistry)..." -ForegroundColor Yellow
aws ecr get-login-password --region $Region | docker login --username AWS --password-stdin $ecrRegistry

if ($LASTEXITCODE -ne 0) {
    Write-Error "ECR authentication failed."
    exit 1
}

# Resolve root workspace path
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$rootDir = (Resolve-Path "$scriptDir\..\..").Path

function Resolve-RepoName([string]$ServiceName, [string]$Env) {
    if ($Env -eq "dev") { return "scancall/$ServiceName" }
    elseif ($Env -eq "prod") { return "scancall-$ServiceName-prod" }
    else { return "scancall/$ServiceName-$Env" }
}

# Microservices to build and push
$services = @(
    @{
        Name       = "api-gateway"
        RepoName   = (Resolve-RepoName "api-gateway" $Environment)
        SourceDir  = Join-Path $rootDir "scancall_api_gateway"
        Dockerfile = Join-Path $rootDir "scancall_api_gateway\Dockerfile"
    },
    @{
        Name       = "core-service"
        RepoName   = (Resolve-RepoName "core-service" $Environment)
        SourceDir  = Join-Path $rootDir "scancall_backend_phase1"
        Dockerfile = Join-Path $rootDir "scancall_backend_phase1\Dockerfile"
    },
    @{
        Name       = "call-service"
        RepoName   = (Resolve-RepoName "call-service" $Environment)
        SourceDir  = Join-Path $rootDir "scancall-call-service"
        Dockerfile = Join-Path $rootDir "scancall-call-service\Dockerfile"
    }
)

foreach ($svc in $services) {
    if ($Environment -eq "prod" -and -not $svc.RepoName.StartsWith("scancall-")) {
        Write-Error "Prod ECR repo '$($svc.RepoName)' must start with 'scancall-'. Aborting!"
        exit 1
    }

    Write-Host "`n==========================================================" -ForegroundColor Cyan
    Write-Host " Building & Pushing: $($svc.RepoName)" -ForegroundColor Cyan
    Write-Host "==========================================================" -ForegroundColor Cyan

    $latestTag = "$ecrRegistry/$($svc.RepoName):latest"
    $versionTag = "$ecrRegistry/$($svc.RepoName):$timestamp"

    Write-Host "Building Docker image from: $($svc.SourceDir)" -ForegroundColor Yellow
    docker build -t $latestTag -t $versionTag -f $svc.Dockerfile $svc.SourceDir

    if ($LASTEXITCODE -ne 0) {
        Write-Error "Docker build failed for $($svc.Name)."
        exit 1
    }

    Write-Host "Pushing image tag: latest" -ForegroundColor Yellow
    docker push $latestTag

    Write-Host "Pushing image tag: $timestamp" -ForegroundColor Yellow
    docker push $versionTag

    Write-Host "[✓] Successfully pushed $($svc.RepoName)" -ForegroundColor Green
}

# 3. Trigger ECS Redeployment
if ($RedeployECS) {
    Write-Host "`n--> Triggering ECS Service redeployments..." -ForegroundColor Yellow
    $clusterName = "scancall-cluster-$Environment"

    foreach ($svc in $services) {
        $serviceName = "scancall-$($svc.Name)-$Environment"
        if ($Environment -eq "prod" -and (-not $clusterName.StartsWith("scancall-") -or -not $serviceName.StartsWith("scancall-"))) {
            Write-Error "Prod ECS cluster/service must start with 'scancall-'. Aborting!"
            exit 1
        }
        Write-Host "Updating ECS Service: $serviceName on cluster: $clusterName" -ForegroundColor Yellow
        aws ecs update-service --cluster $clusterName --service $serviceName --force-new-deployment --region $Region | Out-Null
    }
    Write-Host "[✓] All ECS services signaled for new deployment!" -ForegroundColor Green
}

Write-Host "`n==========================================================" -ForegroundColor Green
Write-Host " ALL SERVICES SUCCESSFULLY BUILT & DEPLOYED TO AWS ECS!" -ForegroundColor Green
Write-Host "==========================================================" -ForegroundColor Green
