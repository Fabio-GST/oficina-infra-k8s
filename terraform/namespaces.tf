# Um namespace por ambiente no mesmo cluster (oficina-hml, oficina-prod). Dois
# clusters dobrariam o custo fixo do EKS no crédito da Academy; a separação por
# namespace mantém homologação e produção isoladas em rede lógica, quotas e
# configuração, e o CD do repo oficina-api escolhe o namespace pela branch.
resource "kubernetes_namespace_v1" "ambiente" {
  for_each = local.namespaces

  metadata {
    name = each.value

    labels = {
      "app.kubernetes.io/part-of" = "oficina"
      "oficina/ambiente"          = each.key
    }
  }

  depends_on = [aws_eks_node_group.principal, aws_eks_addon.basicos]
}

# Teto de recursos por ambiente, para um ambiente não esgotar o cluster.
resource "kubernetes_resource_quota_v1" "ambiente" {
  for_each = local.namespaces

  metadata {
    name      = "quota-${each.key}"
    namespace = kubernetes_namespace_v1.ambiente[each.key].metadata[0].name
  }

  spec {
    hard = {
      # Três microsserviços com HPA (até 3 réplicas cada), Job de migração e Traefik.
      "requests.cpu"    = "2"
      "requests.memory" = "3Gi"
      "limits.cpu"      = "6"
      "limits.memory"   = "7Gi"
      "pods"            = "24"
    }
  }
}
