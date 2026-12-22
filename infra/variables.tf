variable "alert_email" {
  description = "E-mail que recebe os alertas do orçamento mensal (obrigatório, sem valor padrão)."
  type        = string
}

variable "regiao" {
  description = "Região da AWS."
  type        = string
  default     = "us-east-1"
}

variable "projeto" {
  description = "Nome usado em tags e nomes de recursos."
  type        = string
  default     = "refila-pedidos-aws"
}

variable "repositorio_github" {
  description = "Repositório (dono/nome) autorizado a fazer deploy via OIDC."
  type        = string
  default     = "LucasPaton/refila-pedidos-aws"
}

variable "tipo_instancia" {
  description = "Tipo da EC2 (ARM). t4g.small é elegível ao plano gratuito."
  type        = string
  default     = "t4g.small"
}

variable "disco_gb" {
  description = "Tamanho do disco gp3 da EC2 (sistema, imagens e dados do Postgres)."
  type        = number
  default     = 20
}

variable "orcamento_mensal_usd" {
  description = "Limite do orçamento mensal em dólares."
  type        = string
  default     = "10"
}
