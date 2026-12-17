# TechUStart: servidor web en Azure con Terraform

**Autor:** Jhonatan Tipan · Tarea individual: Script de Terraform

Crea una VM Linux (Ubuntu Server 22.04) en Azure con Apache instalado automáticamente y accesible solo por HTTP (puerto 80).

## Archivos

| Archivo | Contenido |
|---|---|
| `variables.tf` | `azure_region` (por defecto `eastus`) y `tamano_vm` (por defecto `Standard_B1s`) |
| `main.tf` | Versiones, proveedor, grupo de recursos, red, seguridad, interfaz, VM, `custom_data` y output |
| `estudiante.tfvars` | Región y tamaño que permite la suscripción Azure for Students |
| `.terraform.lock.hcl` | Versión exacta del proveedor |

## Por qué no se rompe con actualizaciones

- `version = "~> 4.0"` acepta 4.x, pero nunca 5.0, que puede traer cambios incompatibles.
- `.terraform.lock.hcl` está en el repositorio y fija la versión exacta: `terraform init` instala la misma en cualquier PC.

## Seguridad

- El grupo de seguridad abre únicamente el puerto 80. SSH (22) queda bloqueado desde internet.
- La VM usa clave SSH, sin contraseña.
- El ID de la suscripción y el estado (`*.tfstate`) no se suben al repositorio.

## Cómo ejecutarlo

Requisitos: Terraform, Azure CLI y una clave en `~/.ssh/id_rsa.pub` (si no existe: `ssh-keygen -t rsa -b 4096`).

```powershell
cd terraform-azure
az login
$env:ARM_SUBSCRIPTION_ID = az account show --query id -o tsv

terraform init
terraform validate
terraform plan  -var-file="estudiante.tfvars"
terraform apply -var-file="estudiante.tfvars"
```

Al terminar se imprime `ip_publica`. Abrir `http://<ip_publica>`; Apache tarda 1 a 3 minutos en quedar instalado.

Para eliminar todo y no gastar crédito:

```powershell
terraform destroy -var-file="estudiante.tfvars"
```

Con una suscripción sin restricciones de región basta `terraform apply`, que usa los valores por defecto.
