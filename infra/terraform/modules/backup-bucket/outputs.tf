output "bucket_name" {
  value = aws_cloudformation_stack.bucket.outputs["BucketName"]
}

output "bucket_arn" {
  value = "arn:aws:s3:::${aws_cloudformation_stack.bucket.outputs["BucketName"]}"
}

output "region" {
  value = var.region
}
