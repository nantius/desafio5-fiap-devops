variable "name" {
  type = string
}

variable "project_tag" {
  description = "Valor da tag Project usado no filtro do orçamento."
  type        = string
}

variable "monthly_limit_usd" {
  type = number
}

variable "alert_emails" {
  type = list(string)

  validation {
    condition     = length(var.alert_emails) > 0
    error_message = "Informe ao menos um e-mail para os alertas de orçamento."
  }
}

variable "cost_allocation_tags" {
  type    = list(string)
  default = ["Project", "Environment", "CostCenter", "Service"]
}
