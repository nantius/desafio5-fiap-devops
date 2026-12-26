terraform {
  required_version = ">= 1.10.0" # use_lockfile (lock nativo no S3)
  # (setup-terraform no CI usa ~1.16, a mesma versão local)

  required_providers {
    # 6.x: a 5.x lê s3:GetBucketObjectLockConfiguration, que a política (SCP) do AWS Academy nega.
    aws        = { source = "hashicorp/aws", version = "~> 6.0" }
    helm       = { source = "hashicorp/helm", version = "~> 2.17" }
    kubernetes = { source = "hashicorp/kubernetes", version = "~> 2.35" }
    random     = { source = "hashicorp/random", version = "~> 3.6" }
  }

  # Configuração parcial: bucket/key/região são passados pelo ../tf.sh, que
  # escolhe o state do stack (prod ou dr). Cada região tem o próprio bucket de
  # state, então o standby pode ser criado mesmo com a região primária fora.
  backend "s3" {}
}
