#!/bin/bash
# Auto-runs when LocalStack is ready
echo "Creating S3 bucket for fax storage..."

awslocal s3 mb s3://fax-bucket

echo "S3 bucket created: fax-bucket"
awslocal s3 ls
