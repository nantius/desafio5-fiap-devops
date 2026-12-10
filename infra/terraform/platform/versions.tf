terraform {
  required_version = ">= 1.10.0" # use_lockfile (lock nativo no S3)
  # (setup-terraform no CI usa ~1.16, a mesma versão local)

  required_providers {
    aws        = { source = "hashicorp/aws", version = "~> 5.80" }
    helm       = { source = "hashicorp/helm", version = "~> 2.17" }
    kubernetes = { source = "hashicorp/kubernetes", version = "~> 2.35" }
    random     = { source = "hashicorp/random", version = "~> 3.6" }
  }

  # Configuração parcial: bucket/key/região são passados pelo ../tf.sh, que
  # escolhe o state do stack (prod ou dr). Cada região tem o próprio bucket de
  # state, então o standby pode ser criado mesmo com a região primária fora.
  backend "s3" {}
}
