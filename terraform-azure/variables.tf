# Variables del proyecto TechUStart
# Autor: Jhonatan Tipan

variable "azure_region" {
  description = "Región de Azure donde se crean los recursos"
  type        = string
  default     = "eastus" # Este de EE. UU.
}

variable "tamano_vm" {
  description = "Tamaño de la máquina virtual"
  type        = string
  default     = "Standard_B1s" # económico / capa gratuita
}
