# TechUStart: servidor web de desarrollo en Azure
# Autor: Jhonatan Tipan

# 1. Configuración de Terraform: BLOQUEO DE VERSIONES
#    "~> 4.0" acepta 4.x pero nunca 5.0, que puede traer cambios incompatibles.
#    El archivo .terraform.lock.hcl fija además la versión exacta.
terraform {
  required_version = ">= 1.5.0"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 4.0"
    }
  }
}

# 2. Proveedor: la suscripción se lee de la variable de entorno
#    ARM_SUBSCRIPTION_ID, para no escribirla en el repositorio.
provider "azurerm" {
  features {}
}

# 3. Grupo de recursos: contenedor lógico de todo lo demás
resource "azurerm_resource_group" "rg" {
  name     = "rg-techustart-web"
  location = var.azure_region
}

# 4. Red básica: red virtual, subred e IP pública
resource "azurerm_virtual_network" "vnet" {
  name                = "vnet-techustart"
  address_space       = ["10.0.0.0/16"]
  location            = azurerm_resource_group.rg.location
  resource_group_name = azurerm_resource_group.rg.name
}

resource "azurerm_subnet" "subnet" {
  name                 = "subnet-web"
  resource_group_name  = azurerm_resource_group.rg.name
  virtual_network_name = azurerm_virtual_network.vnet.name
  address_prefixes     = ["10.0.1.0/24"]
}

resource "azurerm_public_ip" "ip" {
  name                = "ip-techustart"
  location            = azurerm_resource_group.rg.location
  resource_group_name = azurerm_resource_group.rg.name
  allocation_method   = "Static"
  sku                 = "Standard"
}

# 5. Grupo de seguridad: abre ÚNICAMENTE el puerto 80 (HTTP) de entrada.
#    El resto, incluido SSH (22), lo bloquea la regla por defecto de Azure.
resource "azurerm_network_security_group" "nsg" {
  name                = "nsg-techustart"
  location            = azurerm_resource_group.rg.location
  resource_group_name = azurerm_resource_group.rg.name

  security_rule {
    name                       = "permitir-http"
    priority                   = 100
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "80"
    source_address_prefix      = "*"
    destination_address_prefix = "*"
  }
}

# 6. Interfaz de red: une la VM con la subred y la IP pública
resource "azurerm_network_interface" "nic" {
  name                = "nic-techustart"
  location            = azurerm_resource_group.rg.location
  resource_group_name = azurerm_resource_group.rg.name

  ip_configuration {
    name                          = "interna"
    subnet_id                     = azurerm_subnet.subnet.id
    private_ip_address_allocation = "Dynamic"
    public_ip_address_id          = azurerm_public_ip.ip.id
  }
}

# Sin esta asociación el grupo de seguridad existiría, pero no protegería a la VM
resource "azurerm_network_interface_security_group_association" "nic_nsg" {
  network_interface_id      = azurerm_network_interface.nic.id
  network_security_group_id = azurerm_network_security_group.nsg.id
}

# 7. Máquina virtual Linux
resource "azurerm_linux_virtual_machine" "vm" {
  name                  = "vm-techustart"
  location              = azurerm_resource_group.rg.location
  resource_group_name   = azurerm_resource_group.rg.name
  size                  = var.tamano_vm
  network_interface_ids = [azurerm_network_interface.nic.id]

  # Credenciales SSH: solo clave pública, sin contraseña
  admin_username                  = "azureuser"
  disable_password_authentication = true

  admin_ssh_key {
    username   = "azureuser"
    public_key = file(pathexpand("~/.ssh/id_rsa.pub"))
  }

  os_disk {
    caching              = "ReadWrite"
    storage_account_type = "Standard_LRS"
  }

  # Ubuntu Server 22.04 LTS de Canonical
  source_image_reference {
    publisher = "Canonical"
    offer     = "0001-com-ubuntu-server-jammy"
    sku       = "22_04-lts-gen2"
    version   = "latest"
  }

  # 8. Automatización: se ejecuta una sola vez, en el primer arranque.
  #    replace() quita los saltos de línea de Windows (\r), que romperían el script.
  custom_data = base64encode(replace(<<-EOT
    #!/bin/bash
    sudo apt update && sudo apt install apache2 -y
    echo "<h1>TechUStart</h1><p>Servidor creado con Terraform por Jhonatan Tipan</p>" | sudo tee /var/www/html/index.html
    sudo systemctl enable --now apache2
  EOT
  , "\r", ""))

  # La VM se crea cuando el grupo de seguridad ya la protege
  depends_on = [azurerm_network_interface_security_group_association.nic_nsg]

  # Las directivas de la suscripción pueden agregar una identidad a la VM;
  # se ignora para que Terraform no intente quitarla en cada apply
  lifecycle {
    ignore_changes = [identity]
  }
}

# 9. Salida: IP pública de la VM
output "ip_publica" {
  description = "Dirección IP pública de la VM"
  value       = azurerm_public_ip.ip.ip_address
}
