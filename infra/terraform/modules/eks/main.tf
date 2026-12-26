# Cluster EKS + node group gerenciado.
#
# AWS Academy: a conta não permite criar roles IAM, então a LabRole existente é
# usada pelo control plane e pelos nós. Os pods acessam SQS/DynamoDB/S3 com as
# credenciais do nó (IMDS); por isso o hop limit do IMDS é 2. Em uma conta
# normal o desenho correto é IRSA/Pod Identity com uma role por serviço.

# Criado antes do cluster para definir retenção; sem isso o EKS cria o log
# group com retenção infinita (custo crescente no CloudWatch).
resource "aws_cloudwatch_log_group" "cluster" {
  name              = "/aws/eks/${var.cluster_name}/cluster"
  retention_in_days = var.log_retention_days
}

resource "aws_eks_cluster" "this" {
  name     = var.cluster_name
  version  = var.kubernetes_version
  role_arn = var.lab_role_arn

  vpc_config {
    subnet_ids              = var.private_subnet_ids
    endpoint_private_access = true
    endpoint_public_access  = true
    public_access_cidrs     = var.public_access_cidrs
  }

  access_config {
    authentication_mode                         = "API_AND_CONFIG_MAP"
    bootstrap_cluster_creator_admin_permissions = true
  }

  enabled_cluster_log_types = var.control_plane_log_types

  tags = { Name = var.cluster_name }

  depends_on = [aws_cloudwatch_log_group.cluster]
}

# O default_tags do provider não alcança as instâncias/volumes criados pelo
# Auto Scaling do node group; as tags são repassadas pelo launch template.
resource "aws_launch_template" "nodes" {
  name_prefix = "${var.cluster_name}-nodes-"

  block_device_mappings {
    device_name = "/dev/xvda"
    ebs {
      volume_size           = var.node_disk_size_gb
      volume_type           = "gp3"
      encrypted             = true
      delete_on_termination = true
    }
  }

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required" # IMDSv2 obrigatório
    http_put_response_hop_limit = 2          # permite que pods alcancem o IMDS (sem IRSA no Academy)
  }

  dynamic "tag_specifications" {
    for_each = ["instance", "volume", "network-interface"]
    content {
      resource_type = tag_specifications.value
      tags          = merge(var.propagated_tags, { Name = "${var.cluster_name}-node" })
    }
  }

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_eks_node_group" "this" {
  cluster_name = aws_eks_cluster.this.name
  # Prefixo + create_before_destroy: mudanças que recriam o node group (ex.: subnets)
  # sobem os nós novos antes de drenar os antigos, sem derrubar os serviços.
  node_group_name_prefix = "${var.cluster_name}-nodes-"
  node_role_arn          = var.lab_role_arn
  subnet_ids             = var.node_subnet_ids

  instance_types = var.node_instance_types
  capacity_type  = var.node_capacity_type

  launch_template {
    id      = aws_launch_template.nodes.id
    version = aws_launch_template.nodes.latest_version
  }

  scaling_config {
    desired_size = var.node_desired_size
    min_size     = var.node_min_size
    max_size     = var.node_max_size
  }

  update_config {
    max_unavailable = 1
  }

  labels = {
    role = "worker"
  }

  tags = { Name = "${var.cluster_name}-nodes" }

  lifecycle {
    # O autoscaling (ou um ajuste manual durante incidente) altera o desired;
    # o Terraform não deve desfazer isso a cada apply.
    ignore_changes        = [scaling_config[0].desired_size]
    create_before_destroy = true
  }
}

# Driver CSI do EBS: volumes persistentes (Prometheus, Loki) e snapshots do Velero.
# extraVolumeTags garante as tags FinOps também nos volumes criados pelo Kubernetes.
resource "aws_eks_addon" "ebs_csi" {
  cluster_name                = aws_eks_cluster.this.name
  addon_name                  = "aws-ebs-csi-driver"
  resolve_conflicts_on_create = "OVERWRITE"
  resolve_conflicts_on_update = "OVERWRITE"

  configuration_values = jsonencode({
    controller = {
      extraVolumeTags = var.propagated_tags
    }
  })

  depends_on = [aws_eks_node_group.this]
}

# Métricas de CPU/memória dos pods: base do HPA e do "kubectl top" (rightsizing).
resource "aws_eks_addon" "metrics_server" {
  cluster_name                = aws_eks_cluster.this.name
  addon_name                  = "metrics-server"
  resolve_conflicts_on_create = "OVERWRITE"
  resolve_conflicts_on_update = "OVERWRITE"

  depends_on = [aws_eks_node_group.this]
}
