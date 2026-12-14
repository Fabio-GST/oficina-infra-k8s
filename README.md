# oficina-infra-k8s — Infraestrutura Kubernetes (Terraform)

Repositório **2 de 4** do Tech Challenge FIAP SOAT (Fase 3). Provisiona, na **AWS Academy
(Learner Lab)**, a rede, o cluster Kubernetes gerenciado (EKS) com escalabilidade e o
**API Gateway** que é a entrada única do sistema da oficina mecânica.

| Repositório | Papel |
| --- | --- |
| [oficina-auth-lambda](https://github.com/Fabio-GST/oficina-auth-lambda) | Function Serverless de autenticação por CPF (emite o JWT) |
| **oficina-infra-k8s** (este) | VPC, EKS, namespaces por ambiente, API Gateway, parâmetros no SSM |
| [oficina-infra-db](https://github.com/Fabio-GST/oficina-infra-db) | Banco gerenciado (RDS MySQL) e modelo de dados |
| [oficina-api](https://github.com/Fabio-GST/oficina-api) | Aplicação principal (AdonisJS) executando no EKS — [Swagger/OpenAPI](https://github.com/Fabio-GST/oficina-api/blob/main/docs/openapi.json) |

🎬 **Vídeo de demonstração da Fase 3** (até 15 min): [assistir](https://drive.google.com/file/d/1RDWC32xFUaCeHpzbTpB_Rg1yz7Fi58Ie/view?usp=sharing) — roteiro e capturas no repositório [oficina-api](https://github.com/Fabio-GST/oficina-api/blob/main/docs/roteiro-video-fase-3.md).

## Arquitetura deste repositório

```mermaid
flowchart LR
  subgraph Internet
    C[Cliente / Atendente]
  end

  subgraph AWS["AWS us-east-1 (Learner Lab)"]
    subgraph GW["API Gateway HTTP (1 por ambiente)"]
      GWH["oficina-hml"]
      GWP["oficina-prod"]
    end

    subgraph VPC["VPC 10.20.0.0/16 (sem NAT Gateway)"]
      subgraph PUB["Subnets públicas (2 AZs)"]
        NG["EKS node group<br/>t3.medium · min 2 · max 4<br/>role: LabRole"]
      end
      subgraph PRIV["Subnets privadas (2 AZs)"]
        NLB["NLB interno (1 por ambiente)<br/>Traefik → Ingress dos microsserviços"]
        VL["VPC Link"]
        RDS[("RDS MySQL<br/>repo oficina-infra-db")]
      end
    end

    CP["EKS control plane<br/>oficina · k8s 1.35"]
    SSM[("SSM Parameter Store<br/>/oficina/*")]
    SNS[["SNS oficina-eventos-&lt;amb&gt;<br/>comandos e eventos da Saga"]]
    LAMBDA["Lambda auth<br/>repo oficina-auth-lambda"]
  end

  NR["New Relic<br/>APM · K8s · Logs"]

  C --> GWH & GWP
  GWH & GWP -- "ANY /{proxy+}" --> VL --> NLB --> NG
  GWH & GWP -- "POST /auth/cpf" --> LAMBDA
  CP -. gerencia .-> NG
  NG --> RDS
  NG -- "publica / filas SQS dos serviços assinam" --> SNS
  LAMBDA --> RDS
  AWS -. publica ids .-> SSM
  NG -. nri-bundle .-> NR
```

Dentro do cluster, este repositório cria:

| Recurso | Para quê |
| --- | --- |
| Namespaces `oficina-hml` e `oficina-prod` + `ResourceQuota` | Um cluster, dois ambientes isolados (economia de crédito) |
| `traefik` (Helm, um por namespace) | **Entrada única dos microsserviços**: um NLB interno por ambiente; cada serviço declara um `Ingress` no seu namespace |
| `metrics-server` (Helm) | Métricas de CPU/memória para o **HPA** da aplicação |
| `nri-bundle` (Helm, opcional) | **New Relic**: infra agent + kube-state-metrics, eventos do cluster e coleta de logs (ver [Observabilidade](#observabilidade-new-relic)) |
| `cluster-autoscaler` (Helm, opcional) | Escala o node group entre `nos_minimo` e `nos_maximo` |
| Add-ons `coredns`, `kube-proxy`, `vpc-cni` | Base do EKS |

## Tecnologias

- **Terraform** ≥ 1.5 — providers `aws` 5.x, `kubernetes` 2.x, `helm` 2.x
- Módulos `terraform-aws-modules/vpc` 5.x e `terraform-aws-modules/eks` 20.x
- **Amazon EKS** 1.35, **API Gateway HTTP API** + VPC Link, **SSM Parameter Store**
- **GitHub Actions** (CI com `fmt`/`validate`/`tflint`/`plan` comentado no PR; CD com `apply`)
- Estado remoto em **S3 + DynamoDB**

## Adaptações ao AWS Academy Learner Lab

| Limitação do lab | O que foi feito |
| --- | --- |
| Não cria roles/policies IAM nem OIDC provider | Cluster, node group e Lambda usam a **`LabRole`** existente (`create_iam_role = false`). Nada de IRSA: o Cluster Autoscaler usa as permissões da role dos nós. |
| Credenciais temporárias, expiram a cada sessão | Pipelines usam `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY` / `AWS_SESSION_TOKEN` como secrets; o script [`scripts/atualizar-credenciais-aws.sh`](./scripts/atualizar-credenciais-aws.sh) os renova nos 4 repos. O secret `NEW_RELIC_LICENSE_KEY` (opcional, environments `hml`/`prod`) é fixo. |
| Crédito limitado (~US$ 50–100) | Sem NAT Gateway (nós em subnets públicas), 2 × `t3.medium`, 1 cluster com 2 namespaces, 1 NLB por ambiente em vez de um por microsserviço, sem KMS/log group do control plane. **Destrua ao fim da sessão.** |
| Região | `us-east-1` fixa. |

Custo aproximado com tudo de pé: EKS US$ 0,10/h + 2 nós `t3.medium` US$ 0,08/h + 2 NLBs US$ 0,05/h ≈ **US$ 0,23/h**
(SNS tem custo desprezível no volume do projeto).

## Como executar

### 1. Uma única vez: backend do state

Com o lab iniciado e as credenciais no terminal:

```bash
aws s3api create-bucket --bucket oficina-terraform-state-SEUSUFIXO --region us-east-1
aws s3api put-bucket-versioning --bucket oficina-terraform-state-SEUSUFIXO --versioning-configuration Status=Enabled
aws dynamodb create-table --table-name oficina-terraform-lock \
  --attribute-definitions AttributeName=LockID,AttributeType=S \
  --key-schema AttributeName=LockID,KeyType=HASH --billing-mode PAY_PER_REQUEST
```

Defina nos 4 repositórios as **variáveis** `TF_STATE_BUCKET` e `TF_LOCK_TABLE` (Settings →
Secrets and variables → Actions → Variables).

### 2. A cada sessão do lab: renovar credenciais

```bash
./scripts/atualizar-credenciais-aws.sh
```

O script lê `~/.aws/credentials` (perfil `default`, colado do painel "AWS Details" do lab) e
atualiza os secrets dos 4 repositórios com o `gh` CLI.

### 3. Aplicar localmente

```bash
cd terraform
cp backend.hcl.example backend.hcl        # ajuste o bucket
cp terraform.tfvars.example terraform.tfvars
terraform init -backend-config=backend.hcl
terraform plan
terraform apply
```

Depois do apply (~15 min, o EKS é lento):

```bash
aws eks update-kubeconfig --region us-east-1 --name oficina
kubectl get nodes
kubectl -n kube-system get deploy metrics-server
kubectl get ns oficina-hml oficina-prod
```

### 4. Habilitar o API Gateway

O gateway aponta para o NLB interno que o Traefik de cada ambiente cria. O NLB só existe depois
que o Helm release é aplicado, e o Terraform precisa localizá-lo já no `plan`. Portanto:

1. `terraform apply` aqui com `habilitar_gateway = false` (padrão) — cria cluster, namespaces,
   Traefik (com o NLB) e o tópico SNS;
2. aguardar o NLB ficar `active` (1 a 3 minutos);
3. `terraform apply -var habilitar_gateway=true` — ou setar a variável `HABILITAR_GATEWAY=true`
   no repositório para o CD fazer isso.

O deploy dos microsserviços pode ocorrer antes ou depois do passo 3: sem `Ingress` declarado, o
gateway responde 404.

A URL de cada ambiente sai em `terraform output gateway_urls` e em
`/oficina/<amb>/gateway/url` no SSM.

### 5. Fim da sessão

```bash
terraform destroy
```

ou pelo GitHub: **Actions → CD → Run workflow → destruir = true**.

## Observabilidade (New Relic)

Decisão na [RFC 0004](https://github.com/Fabio-GST/oficina-api/blob/main/docs/rfc/0004-observabilidade.md)
do `oficina-api`. Este repositório instala o Helm chart
[`nri-bundle`](https://github.com/newrelic/helm-charts/tree/master/charts/nri-bundle)
([`terraform/observabilidade.tf`](./terraform/observabilidade.tf)) no namespace `newrelic`, com
`global.cluster = oficina` e `lowDataMode`:

| Componente | O que envia |
| --- | --- |
| `newrelic-infrastructure` + `kube-state-metrics` | CPU/memória por pod e nó, réplicas do HPA, reinícios (`K8sPodSample`, `K8sContainerSample`, `K8sNodeSample`, `K8sDeploymentSample`) |
| `nri-kube-events` | Eventos do cluster (`CrashLoopBackOff`, `OOMKilled`, scheduling) |
| `newrelic-logging` (Fluent Bit) | stdout dos containers → **Logs**; as linhas JSON da API já têm `trace.id`, correlacionando log ↔ trace do APM |
| `nri-metadata-injection` | Metadados do Kubernetes nos traces do APM da API |

Sem IAM/IRSA: só a license key. Variáveis Terraform: `habilitar_new_relic` (default `true`) e
`new_relic_license_key` (sensível, vinda de `TF_VAR_new_relic_license_key`). Nos pipelines, se o
secret `NEW_RELIC_LICENSE_KEY` não existir (ou `HABILITAR_NEW_RELIC=false` nas variáveis do
repo), o bundle é pulado com um aviso e o resto da infra sobe normalmente.

Localmente:

```bash
export TF_VAR_new_relic_license_key="<ingest license key>"; terraform apply
```

```bash
kubectl -n newrelic get pods
```

Os dashboards (JSON importável), as consultas NRQL e as condições de alerta estão em
[`docs/observabilidade/`](https://github.com/Fabio-GST/oficina-api/tree/main/docs/observabilidade)
do `oficina-api`. Custo nos nós: ~250 Mi de memória por nó (agent + Fluent Bit) — já previsto no
`t3.medium`.

## Deploy automático (CI/CD)

| Evento | Workflow | O que faz |
| --- | --- | --- |
| Pull request para `homolog`/`main` | [`ci.yml`](./.github/workflows/ci.yml) | `terraform fmt`, `validate`, `tflint` e `plan` (comentado no PR) |
| Push em `homolog` | [`cd.yml`](./.github/workflows/cd.yml) | `terraform apply` no environment **hml** |
| Push em `main` | [`cd.yml`](./.github/workflows/cd.yml) | `terraform apply` no environment **prod** |

A infraestrutura é compartilhada pelos dois ambientes (namespaces no mesmo cluster), então os
dois pipelines aplicam o mesmo state de forma serializada; a diferença é o environment do
GitHub, que pode exigir aprovação manual em `prod`. `main` e `homolog` são protegidas:
sem commit direto, merge apenas por pull request.

## Contrato com os outros repositórios (SSM)

| Parâmetro | Consumido por |
| --- | --- |
| `/oficina/vpc/id`, `/oficina/vpc/subnets-privadas`, `/oficina/vpc/subnets-publicas`, `/oficina/vpc/cidr` | oficina-infra-db, oficina-auth-lambda |
| `/oficina/eks/nome`, `/oficina/eks/sg-nos` | microsserviços (kubeconfig), repositórios de banco (liberam a porta para os nós) |
| `/oficina/<amb>/namespace` | microsserviços |
| `/oficina/<amb>/gateway/id`, `/oficina/<amb>/gateway/url` | oficina-auth-lambda (adiciona a rota `/auth/cpf`), microsserviços (smoke test) |
| `/oficina/<amb>/eventos/topico-arn` | microsserviços (publicação e assinatura da fila SQS de cada um) |
| `/oficina/iam/lab-role-arn` | oficina-auth-lambda |

## Decisões registradas

- Um cluster com namespaces por ambiente, sem NAT Gateway e sem IRSA — consequências diretas
  do crédito e das restrições de IAM do Learner Lab (RFC "escolha da nuvem" no repo
  oficina-api).
- API Gateway HTTP API com VPC Link em vez de ALB: o AWS Load Balancer Controller exige IRSA; o
  NLB nativo do `Service` dispensa controladores da AWS.
- Fase 4: um Traefik por namespace atrás desse NLB, para três microsserviços compartilharem um
  único balanceador por ambiente. Traefik com RBAC restrito ao namespace e apenas o provider de
  `Ingress`; por isso os `Ingress` dos serviços **não** definem `spec.ingressClassName`.
- Fase 4: tópico SNS por ambiente como barramento de comandos e eventos da Saga (ADR 0009 no
  repo oficina-api). Filas, DLQs e assinaturas pertencem a cada microsserviço.
- HPA (na aplicação) + Cluster Autoscaler (aqui) cobrem escalabilidade de pods e de nós.
