terraform {
  required_version = ">= 1.6"

  # Estado local (terraform.tfstate nesta pasta, fora do Git). Limitação conhecida: o estado
  # contém a senha do Postgres e só existe nesta máquina; para trabalho em equipe use um backend S3.
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }
}

provider "aws" {
  region = var.regiao

  default_tags {
    tags = {
      Projeto       = var.projeto
      GerenciadoPor = "terraform"
    }
  }
}
