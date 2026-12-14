# ---------------------------------------------------------------------------
# Entrada HTTP dos microsserviços (Fase 4): um Traefik por ambiente.
#
# Com três serviços por ambiente, um NLB por Service custaria seis balanceadores.
# Em vez disso, cada namespace recebe um Traefik exposto por UM NLB interno; os
# serviços passam a ser ClusterIP e declaram um Ingress no próprio namespace:
#
#   /billing/*   → oficina-billing-service
#   /execucao/*  → oficina-execucao-service
#   demais rotas → oficina-os-service
#
# Cada instância enxerga apenas o seu namespace (RBAC namespaced), o que mantém
# homologação e produção isoladas. Consequência do RBAC namespaced: o Traefik
# não lê IngressClass, então os Ingress dos serviços NÃO devem definir
# `spec.ingressClassName`.
#
# O NLB é criado pelo cloud-controller do EKS (sem AWS Load Balancer Controller,
# que exigiria IRSA) e localizado pelo API Gateway em api-gateway.tf.
# ---------------------------------------------------------------------------
resource "helm_release" "traefik" {
  for_each = var.habilitar_ingress ? local.namespaces : {}

  name       = var.nome_service_entrada
  namespace  = kubernetes_namespace_v1.ambiente[each.key].metadata[0].name
  repository = "https://traefik.github.io/charts"
  chart      = "traefik"
  version    = "43.3.0"

  # Só o provider de Ingress é usado; os CRDs do Traefik não são necessários e
  # seriam recursos de cluster disputados pelas duas instalações.
  skip_crds = true

  values = [yamlencode({
    rbac = {
      namespaced = true
    }

    ingressClass = {
      enabled = false
    }

    providers = {
      kubernetesCRD = {
        enabled = false
      }
      kubernetesGateway = {
        enabled = false
      }
      kubernetesIngress = {
        enabled = true
      }
    }

    ports = {
      websecure = {
        expose = {
          default = false
        }
      }
    }

    service = {
      annotations = {
        "service.beta.kubernetes.io/aws-load-balancer-type"     = "nlb"
        "service.beta.kubernetes.io/aws-load-balancer-internal" = "true"
      }
    }

    # A ResourceQuota do namespace exige requests e limits declarados.
    resources = {
      requests = {
        cpu    = "50m"
        memory = "96Mi"
      }
      limits = {
        cpu    = "300m"
        memory = "192Mi"
      }
    }
  })]

  depends_on = [
    aws_eks_node_group.principal,
    aws_eks_addon.basicos,
    kubernetes_resource_quota_v1.ambiente,
  ]
}
