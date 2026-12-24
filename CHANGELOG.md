# Changelog

All notable changes to this repository are documented here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses [Semantic Versioning](https://semver.org/).

## [Unreleased]

### Added

- `modules/s3-bucket`: optional `expiration_days` (default `null`) expires current object versions after that many days; the existing `noncurrent_version_expiration_days` then removes them. It lets a bucket that holds personal data keep it for a fixed period and no longer. The plan fails when it is combined with `object_lock_retention_days`, because the module keeps locked versions forever and the data would outlive the expiry.

## [0.11.0] - 2026-12-17

### Added

- `modules/env-schedule`: `ec2_instances` (default `{}`) stops EC2 instances on `stop_schedule` and starts them with the databases, through `stop-ec2-<key>` and `start-ec2-<key>` schedules. The scheduler and operator roles may start and stop only the named instances, and the operator role can read instance state. With `kms_key_arn` set, both may also let EC2 create a decrypt grant for a volume on that key; without it, an instance whose volume is under a customer-managed key accepts the start call and falls back to stopped. The module now accepts instances alone. The operator workflow that replays the schedules ignores the new `ec2` kind until it learns it, so a manual start or stop does not include instances before then.

## [0.10.0] - 2026-12-11

### Added

- `modules/ssm-egress-proxy`: `extra_connect_ports` (default `[]`) lets squid tunnel to ports besides 443 and opens each in the security group to the same `egress_ipv4_cidrs`. A web page that keeps a websocket on a non-standard TLS port (for example 9090) failed through the proxy, because squid answered `CONNECT` to that port with 403. The default keeps the proxy HTTPS-only.

## [0.9.1] - 2026-11-24

### Fixed

- `modules/ssm-egress-proxy`: the default `instance_type` is now `t4g.micro`. On the old default, `t4g.nano` (512 MiB), the `dnf upgrade` at boot ran out of memory, the SSM agent stopped answering and port-forwarding sessions hung at Connecting. Callers that set `t4g.nano` explicitly should move to `t4g.micro` or larger.

## [0.9.0] - 2026-11-24

### Added

- `modules/ssm-egress-proxy`: one Graviton instance in a private subnet running squid on its loopback, with no inbound rule, reached only through an SSM port-forwarding session. Its HTTPS egress goes only to the ranges in the required `egress_ipv4_cidrs`. It lets people call partners that allowlist the VPC's NAT IPs, from a laptop with a changing IP. Squid tunnels HTTPS only, caches nothing, drops the `Via` and `X-Forwarded-For` headers and, with `allowed_domains`, refuses any other destination. IMDSv2 only, root volume encrypted with the given key, the AMI read from the public Amazon Linux 2023 parameter and ignored after creation.

## [0.8.0] - 2026-11-17

### Added

- `modules/apigw-http-lambda`: optional `custom_domain` (`domain_name`, `certificate_arn`). It creates a regional domain with the `TLS_1_2` security policy and maps its root to the `$default` stage; `custom_domain_url` and `custom_domain_target` (the alias target for a DNS record) are null without one.

### Changed

- `modules/apigw-http-lambda`: `routes` accepts named path parameters as whole segments, for example `POST /webhooks/acme/{token}`, and the route's invoke permission matches one segment of any value there. Greedy parameters, partial segments and `$default` are still refused.

## [0.7.1] - 2026-11-08

### Fixed

- `modules/env-schedule`: with `start_schedule = null`, the disabled start schedules used `cron(0 0 1 1 ? 2199)`, which EventBridge Scheduler refuses ("invalid because it will never schedule an invocation"), so the first apply failed on every start schedule. They now carry a yearly `cron(0 0 1 1 ? *)`, which never runs while the schedule is disabled.

## [0.7.0] - 2026-11-08

### Added

- `modules/env-schedule`: EventBridge Scheduler schedules that scale ECS services to zero and stop RDS instances on one cron, then start databases and services on two later crons, read in an IANA time zone. With no start cron the start schedules exist disabled, so the environment stays off until an operator starts it. The scheduler role may only start and stop the named instances and update the named services. An optional operator role lets one GitHub repository environment, through OIDC, read the group's schedules and act on the same targets.
- `modules/ecs-service`: optional `ignore_desired_count` (default `false`) for Terraform-managed services. When `true`, the service is created as `aws_ecs_service.desired_count_ignored`, which ignores `desired_count`, so a schedule that scales the service to zero is not undone by the next apply. Moving a live service needs a `moved` block from `aws_ecs_service.terraform_managed[0]`.

## [0.6.2] - 2026-11-06

### Added

- `modules/vpc`: optional `single_nat_gateway` (default `false`). When `true`, the module creates one NAT gateway and Elastic IP, in the first zone, and every private route table routes through it. For environments where cost or the account's Elastic IP quota matters more than zone isolation.

## [0.6.1] - 2026-11-05

### Fixed

- `modules/rds-postgres`: the `rds.force_ssl` and `ssl_min_protocol_version` parameters now set `apply_method = "pending-reboot"`, which is what RDS reports for them. With the provider default (`immediate`) every plan showed an in-place change to the parameter group, and anything that depended on the database module was re-read at apply time.

## [0.6.0] - 2026-11-02

### Changed

- `scripts/check.sh` deletes the untracked `.terraform.lock.hcl` files before the terraform-docs step, so the Providers table shows the version constraint (`~> 6.0`) and a new provider release no longer makes every README out of date.

### Added

- `modules/sqs-queue`: encrypted queue with a dead-letter queue, redrive after `max_receive_count` receives, a redrive allow policy, TLS-only queue policies and an alarm on the dead-letter queue.
- `modules/lambda`: one function with an execution role, an encrypted log group, optional VPC access, `policy_statements` for extra permissions and a placeholder zip. The module always starts on the placeholder and Terraform ignores `filename` and `source_code_hash` after creation, so a deploy workflow owns the code; there is no input for your own zip. `kms_key_arn` is optional and used only with `environment_variables` (the key, the function's `kms_key_arn` and the role's `kms:Decrypt` are left out otherwise). Adds the `hashicorp/archive` provider (`~> 2.0`) for the placeholder.
- `modules/apigw-http-lambda`: HTTP API with a fixed list of exact routes to one function, one invoke permission per route, throttling on the stage and every route, and encrypted access logs without request bodies or headers.

## [0.5.1] - 2026-10-26

### Added

- `modules/ci-oidc-role`: optional `github_immutable_ids` (`owner_id`, `repository_id`) for repositories with GitHub's immutable OIDC subject claims. The trust policy then matches `repo:<owner>@<owner_id>/<name>@<repository_id>:environment:<environment>` exactly; without it, tokens from such a repository were refused.

## [0.5.0] - 2026-10-26

### Added

- `modules/ci-oidc-role`: optional `static_site_bucket_arns`, `static_site_kms_key_arns` and `cloudfront_distribution_arns`, so the same role can sync a static site build into S3 (SSE-KMS) and invalidate its CloudFront distribution. Each statement is left out while its list is empty. All three lists must hold well-formed ARNs without wildcards; KMS aliases and bare distribution IDs are refused.

## [0.4.0] - 2026-10-24

### Added

- `modules/acm-certificate`: public ACM certificate validated by DNS in an existing Route 53 hosted zone, one validation record per distinct name, waits until the certificate is issued.

## [0.3.1] - 2026-10-24

### Added

- `modules/ecs-service`: optional `command` and `entry_point` on each container, for images that need their `CMD` or `ENTRYPOINT` replaced.
- `modules/ecs-service`: optional `health_check_interval` and `health_check_timeout` in `load_balancer`, with a validation that the timeout is shorter than the interval.

## [0.3.0] - 2026-10-24

Adds the modules a three-tier web application on AWS needs (network, database, static app bucket, edge and web ACL) and moves the whole library to the AWS provider 6.x.

### Added

- `modules/s3-bucket`: private bucket with KMS encryption, versioning, Block Public Access, TLS-only policy, optional compliance-mode Object Lock and optional CloudFront origin access control read access.
- `modules/vpc`: three-tier VPC over 2 to 6 zones with a NAT gateway and Elastic IP per zone, S3 and interface endpoints, KMS-encrypted flow logs and an emptied default security group.
- `modules/rds-postgres`: encrypted, private, TLS-only PostgreSQL instance with a managed administrator secret, generated credentials per application role, PostgreSQL logs, a free-storage alarm and an optional RDS Proxy.
- `modules/waf-web-acl`: CloudFront web ACL with configurable AWS managed rule groups, an optional per-IP rate limit and a KMS-encrypted log group with redacted headers, path and query string.
- `modules/cloudfront-spa`: CloudFront distribution for a single-page app served from a private S3 bucket through origin access control, with a route rewrite function, security headers, optional CloudWatch access logs and optional backend paths to an internal load balancer through a VPC origin.

### Changed

- `modules/s3-bucket`: `name` must not be empty, `kms_key_arn` no longer accepts null (it would have fallen back to the AWS-managed key), and the two lifecycle day inputs must be at least 1.
- **Breaking:** every module now requires the AWS provider `~> 6.0` (was `~> 5.0`; `ci-oidc-role` was `>= 5.81, < 6.0`). Callers on 5.x must upgrade the provider before taking this version.
- CI runs Terraform 1.15.3 (was 1.8.3).

### Migration from v0.2.x

1. Upgrade the AWS provider constraint of every root module that uses these modules to `~> 6.0`, and run `terraform init -upgrade`.
2. Replace `data.aws_region.<name>.name` with `.region` in your own code if you use it; the modules already do.
3. Change `?ref=v0.2.x` to `?ref=v0.3.0` and run `terraform plan`. The existing modules have no input or output changes, so the plan should show only what the provider upgrade itself changes.

## [0.2.1] - 2026-10-23

Repository renamed; references updated; no functional change.

## [0.2.0] - 2026-10-23

The shared library is split into small, single-purpose modules, so that a workload composes the pieces it needs instead of taking one large module.

### Added

- `modules/tags`: mandatory (`Environment`, `Service`, `Repository`, `ManagedBy`), optional and custom tags validated in one place; output `all_tags` is passed to the `tags` input of every other module.
- `modules/kms`: rotating key and alias, key policy from named inputs (management, encrypt and decrypt principals, service grants with conditions, extra statements).
- `modules/ecr`: immutable, scanned, KMS-encrypted repository with a lifecycle policy and an optional pull policy for other accounts; creates its own key through `../kms` unless `create_kms_key = false`.
- `modules/security-group`: one group whose ingress and egress rules are inputs; closed by default.
- `modules/alb`: external application load balancer with its own security group, `cloudfront_only`, CIDR and prefix list ingress, HTTPS listeners that answer 403 by default, and header-based forwarding rules.
- `modules/ecs-service-alarms`: CPU, memory, desired-versus-running, deployment count and running-task alarms, plus target 5xx and healthy host alarms when a load balancer is given.
- `modules/sns-topic`: encrypted topic, CloudWatch publish policy and email or HTTPS subscriptions.
- `modules/ci-oidc-role`: GitHub OIDC deploy role whose trust is the exact `repo:<owner>/<name>:environment:<environment>` subject, with ECR push, ECS deploy and `iam:PassRole` limited to the listed resources.
- A `terraform test` suite with `mock_provider "aws"` and an `examples/basic` configuration in every module.
- `scripts/check.sh` (all checks), `scripts/check-no-foreign-identifiers.sh` with its test, a CI workflow and pre-commit hooks for both.

### Changed

- `modules/ecs-service` is service-only: task definition, service, target group and listener rule, log group, roles and autoscaling. It no longer creates security groups or rules.
- `modules/ecs-cluster` names the cluster `<name>-<environment>` and takes tags from the tags module.
- `examples/ordering-agent` is rebuilt from the small modules.
- `.trivyignore` no longer ignores `AWS-0104`; open egress now lives in the caller that asks for it. It ignores `AWS-0053` for the external load balancer, justified in `modules/alb/README.md`.

### Removed

- `modules/ecs-service`: input `vpc_id` (the target group takes `load_balancer.vpc_id`), `load_balancer.alb_security_group_id`, output `security_group_id`, and the resources `aws_security_group.this`, `aws_vpc_security_group_ingress_rule.from_alb` and `aws_vpc_security_group_egress_rule.all`.
- `modules/ecs-service` and `modules/ecs-cluster` no longer add the tags `Environment`, `Service` and `ManagedBy`; they add `Name` and pass through the `tags` input.

### Migration from v0.1.0

1. Add a `tags` module call and pass `module.tags.all_tags` as `tags` everywhere. Tags that v0.1.0 added itself now come from the module.
2. `ecs-cluster`: the cluster is named `<name>-<environment>`. To keep the name `ordering-integration`, set `name = "ordering"` and `environment = "integration"`.
3. `ecs-service`:
   - Create the task security group with `modules/security-group` (an ingress rule from the load balancer group on the container port, and the egress you need) and pass `security_group_ids = [module.task_security_group.security_group_id]`.
   - Remove `vpc_id` and `load_balancer.alb_security_group_id`; add `load_balancer.vpc_id`.
   - Replace `module.service.security_group_id` with the id of your security group module.
4. Security groups are now named with a prefix (`<name>-<environment>-`) so a replacement can be created before the old group is destroyed. Applying over a live v0.1.0 stack replaces the group; nothing is replaced if you start from a fresh state.
5. Resource addresses change (a security group moves from `module.service` to its own module call). Use `moved` blocks or `terraform state mv` for a live stack. The `ordering` stack in `clevercards-ai-tools` was never applied and lists its address changes in `terraform/ordering/README.md`.
6. Pin `?ref=v0.2.0`.

## [0.1.0] - 2026-10-23

### Added

- `modules/ecs-cluster`: ECS cluster with Container Insights, `FARGATE` and `FARGATE_SPOT` capacity providers, optional encrypted ECS Exec logging.
- `modules/ecs-service`: Fargate service with task definition, security group, ALB target group and listener rule, per-service log group, least-privilege execution and task roles, autoscaling, and Terraform ignoring task definition and desired count changes by default.
- `examples/ordering-agent`: two-container task (agent behind an ALB, MCP sidecar on loopback) with a customer-managed-KMS DynamoDB table.
- `terraform test` suites using `mock_provider "aws"`; they need no AWS credentials.
