
terraform {
  required_version = ">= 1.5.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

# -----------------------------
# VARIABLES
# -----------------------------

variable "aws_region" {
  type    = string
  default = "ap-south-1"
}

variable "instance_type" {
  type    = string
  default = "t3.micro"
}



# -----------------------------
# AWS PROVIDER
# -----------------------------

provider "aws" {
  region = var.aws_region
}

data "aws_caller_identity" "current" {}

data "aws_partition" "current" {}

# -----------------------------
# DEFAULT VPC
# -----------------------------

data "aws_vpc" "default" {
  default = true
}

data "aws_subnets" "default" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.default.id]
  }
}

# -----------------------------
# ECR REPOSITORY
# -----------------------------

resource "aws_ecr_repository" "nexora" {
  name                 = "nexora-website"
  image_tag_mutability = "MUTABLE"
  force_delete         = true

  image_scanning_configuration {
    scan_on_push = true
  }

  tags = {
    Name = "nexora-ecr"
  }
}

resource "aws_ecr_lifecycle_policy" "nexora" {
  repository = aws_ecr_repository.nexora.name

  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "Keep latest 10 images"

      selection = {
        tagStatus   = "any"
        countType   = "imageCountMoreThan"
        countNumber = 10
      }

      action = {
        type = "expire"
      }
    }]
  })
}

# -----------------------------
# SECURITY GROUP
# -----------------------------

resource "aws_security_group" "web_sg" {
  name        = "nexora-web-sg"
  description = "Allow website HTTP traffic"
  vpc_id      = data.aws_vpc.default.id

  ingress {
    description = "HTTP"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "nexora-web-sg"
  }
}

# -----------------------------
# EC2 IAM ROLE
# -----------------------------

resource "aws_iam_role" "ec2_role" {
  name = "nexora-ec2-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"

    Statement = [{
      Effect = "Allow"

      Principal = {
        Service = "ec2.amazonaws.com"
      }

      Action = "sts:AssumeRole"
    }]
  })
}

# EC2 can pull images from ECR

resource "aws_iam_role_policy_attachment" "ec2_ecr_read" {
  role = aws_iam_role.ec2_role.name

  policy_arn = "arn:${data.aws_partition.current.partition}:iam::aws:policy/AmazonEC2ContainerRegistryReadOnly"
}

# EC2 can communicate with Systems Manager

resource "aws_iam_role_policy_attachment" "ec2_ssm" {
  role = aws_iam_role.ec2_role.name

  policy_arn = "arn:${data.aws_partition.current.partition}:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

# -----------------------------
# EC2 INSTANCE PROFILE
# -----------------------------

resource "aws_iam_instance_profile" "ec2_profile" {
  name = "nexora-ec2-profile"
  role = aws_iam_role.ec2_role.name
}

# -----------------------------
# EC2 INSTANCE
# -----------------------------

resource "aws_instance" "web" {
  ami                         = "ami-0717b6e82876e98bf"
  instance_type               = var.instance_type
  subnet_id                   = data.aws_subnets.default.ids[0]
  associate_public_ip_address = true

  vpc_security_group_ids = [
    aws_security_group.web_sg.id
  ]

  # Attach EC2 IAM role through instance profile
  iam_instance_profile = aws_iam_instance_profile.ec2_profile.name

  root_block_device {
    volume_size = 12
    volume_type = "gp3"
  }

  user_data = <<-EOF
    #!/bin/bash
    set -eux

    apt-get update
    apt-get install -y docker.io awscli snapd

    systemctl enable docker
    systemctl start docker

    if ! snap list amazon-ssm-agent >/dev/null 2>&1; then
      snap install amazon-ssm-agent --classic
    fi

    systemctl enable snap.amazon-ssm-agent.amazon-ssm-agent.service
    systemctl restart snap.amazon-ssm-agent.amazon-ssm-agent.service

    mkdir -p /opt/nexora
  EOF

  depends_on = [
    aws_iam_role_policy_attachment.ec2_ecr_read,
    aws_iam_role_policy_attachment.ec2_ssm
  ]

  tags = {
    Name = "NEXORA-Website-Server"
  }
}

# -----------------------------
# GITHUB ACTIONS IAM USER POLICY
# -----------------------------
# This attaches permissions to an EXISTING IAM user.
# GitHub uses that user's access key and secret key.



# -----------------------------
# OUTPUTS
# -----------------------------

output "ec2_public_ip" {
  value = aws_instance.web.public_ip
}

output "ec2_instance_id" {
  value = aws_instance.web.id
}

output "website_url" {
  value = "http://${aws_instance.web.public_ip}"
}

output "ecr_repository_url" {
  value = aws_ecr_repository.nexora.repository_url
}

output "ecr_registry" {
  value = split("/", aws_ecr_repository.nexora.repository_url)[0]
}

output "ec2_instance_id" {
  value = aws_instance.web.id
}