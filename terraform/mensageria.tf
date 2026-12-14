# ---------------------------------------------------------------------------
# Mensageria compartilhada entre os microsserviços (Fase 4).
#
# Um tópico SNS por ambiente recebe todos os comandos e eventos da Saga. Cada
# microsserviço cria, no próprio repositório, a sua fila SQS, a DLQ e a
# assinatura neste tópico com filtro pelo atributo `tipo`. Aqui fica apenas o
# que é comum aos três.
#
# Decisão e contratos: ADR 0009 e docs/contratos no repo oficina-api.
# ---------------------------------------------------------------------------
resource "aws_sns_topic" "eventos" {
  for_each = toset(var.ambientes)

  name = "oficina-eventos-${each.key}"

  tags = {
    ambiente = each.key
  }
}
