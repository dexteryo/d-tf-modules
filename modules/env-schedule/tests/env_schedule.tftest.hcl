mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = {
      account_id = "123456789012"
    }
  }

  mock_data "aws_region" {
    defaults = {
      region = "eu-west-1"
    }
  }

  mock_resource "aws_iam_role" {
    defaults = {
      arn = "arn:aws:iam::123456789012:role/ordering-integration-scheduler"
    }
  }
}

variables {
  name          = "ordering"
  environment   = "integration"
  tags          = { Environment = "integration" }
  timezone      = "Europe/Dublin"
  stop_schedule = "cron(0 20 ? * MON-FRI *)"
  ecs_services = {
    api = {
      cluster_name  = "ordering-integration"
      service_name  = "ordering-api-integration"
      desired_count = 2
    }
  }
  db_instances = {
    main = "ordering-integration-postgres"
  }
}

run "group_and_schedules_are_named_from_the_inputs" {
  command = apply

  assert {
    condition     = aws_scheduler_schedule_group.this.name == "ordering-integration" && aws_scheduler_schedule_group.this.tags["Environment"] == "integration"
    error_message = "The group is named <name>-<environment> and tagged."
  }

  assert {
    condition = (
      aws_scheduler_schedule.stop_database["main"].name == "ordering-integration-stop-db-main" &&
      aws_scheduler_schedule.start_database["main"].name == "ordering-integration-start-db-main" &&
      aws_scheduler_schedule.stop_service["api"].name == "ordering-integration-stop-svc-api" &&
      aws_scheduler_schedule.start_service["api"].name == "ordering-integration-start-svc-api"
    )
    error_message = "Schedules are named <group>-<stop|start>-<db|svc>-<key>, which the operator workflow relies on."
  }

  assert {
    condition     = alltrue([for schedule in concat(values(aws_scheduler_schedule.stop_database), values(aws_scheduler_schedule.stop_service), values(aws_scheduler_schedule.start_database), values(aws_scheduler_schedule.start_service)) : schedule.group_name == "ordering-integration" && schedule.schedule_expression_timezone == "Europe/Dublin"])
    error_message = "Every schedule must sit in the group and read its cron in the given time zone."
  }
}

run "stop_scales_services_to_zero_and_stops_databases" {
  command = apply

  assert {
    condition     = aws_scheduler_schedule.stop_service["api"].schedule_expression == var.stop_schedule && aws_scheduler_schedule.stop_database["main"].schedule_expression == var.stop_schedule
    error_message = "Services and databases stop on stop_schedule."
  }

  assert {
    condition     = aws_scheduler_schedule.stop_service["api"].target[0].arn == "arn:aws:scheduler:::aws-sdk:ecs:updateService" && jsondecode(aws_scheduler_schedule.stop_service["api"].target[0].input) == { Cluster = "ordering-integration", Service = "ordering-api-integration", DesiredCount = 0 }
    error_message = "The stop schedule must set the service's desired count to zero."
  }

  assert {
    condition     = aws_scheduler_schedule.stop_database["main"].target[0].arn == "arn:aws:scheduler:::aws-sdk:rds:stopDBInstance" && jsondecode(aws_scheduler_schedule.stop_database["main"].target[0].input) == { DbInstanceIdentifier = "ordering-integration-postgres" }
    error_message = "The stop schedule must stop the DB instance."
  }

  assert {
    condition     = aws_scheduler_schedule.stop_service["api"].state == "ENABLED" && aws_scheduler_schedule.stop_database["main"].state == "ENABLED"
    error_message = "Stop schedules are always enabled."
  }
}

run "without_start_schedule_the_start_schedules_exist_disabled" {
  command = apply

  assert {
    condition     = aws_scheduler_schedule.start_service["api"].state == "DISABLED" && aws_scheduler_schedule.start_database["main"].state == "DISABLED"
    error_message = "With no start_schedule the environment must only start when an operator starts it."
  }

  assert {
    condition     = aws_scheduler_schedule.start_service["api"].schedule_expression == "cron(0 0 1 1 ? *)" && aws_scheduler_schedule.start_database["main"].schedule_expression == "cron(0 0 1 1 ? *)"
    error_message = "Disabled start schedules need an expression with future runs, because EventBridge Scheduler refuses one that never runs even on a disabled schedule."
  }

  assert {
    condition     = jsondecode(aws_scheduler_schedule.start_service["api"].target[0].input).DesiredCount == 2 && aws_scheduler_schedule.start_database["main"].target[0].arn == "arn:aws:scheduler:::aws-sdk:rds:startDBInstance"
    error_message = "Disabled start schedules still carry the targets the operator workflow replays."
  }
}

run "start_schedule_starts_databases_before_services" {
  command = apply

  variables {
    start_schedule = {
      databases = "cron(40 7 ? * MON-FRI *)"
      services  = "cron(55 7 ? * MON-FRI *)"
    }
  }

  assert {
    condition     = aws_scheduler_schedule.start_database["main"].state == "ENABLED" && aws_scheduler_schedule.start_database["main"].schedule_expression == "cron(40 7 ? * MON-FRI *)"
    error_message = "Databases start on start_schedule.databases."
  }

  assert {
    condition     = aws_scheduler_schedule.start_service["api"].state == "ENABLED" && aws_scheduler_schedule.start_service["api"].schedule_expression == "cron(55 7 ? * MON-FRI *)"
    error_message = "Services start on start_schedule.services."
  }

  assert {
    condition     = jsondecode(aws_scheduler_schedule.start_service["api"].target[0].input) == { Cluster = "ordering-integration", Service = "ordering-api-integration", DesiredCount = 2 }
    error_message = "The start restores the configured desired count."
  }
}

run "scheduler_role_trusts_only_scheduler_in_this_account" {
  command = apply

  assert {
    condition     = jsondecode(aws_iam_role.scheduler.assume_role_policy).Statement[0].Principal == { Service = "scheduler.amazonaws.com" }
    error_message = "Only EventBridge Scheduler may assume the scheduler role."
  }

  assert {
    condition     = jsondecode(aws_iam_role.scheduler.assume_role_policy).Statement[0].Condition.StringEquals["aws:SourceAccount"] == "123456789012"
    error_message = "The trust must be limited to this account (confused deputy protection)."
  }
}

run "scheduler_policy_names_each_target_exactly" {
  command = apply

  assert {
    condition = jsondecode(aws_iam_role_policy.scheduler.policy).Statement == [
      {
        Sid      = "StopAndStartDatabases"
        Effect   = "Allow"
        Action   = ["rds:StartDBInstance", "rds:StopDBInstance"]
        Resource = ["arn:aws:rds:eu-west-1:123456789012:db:ordering-integration-postgres"]
      },
      {
        Sid      = "ScaleServices"
        Effect   = "Allow"
        Action   = ["ecs:UpdateService"]
        Resource = ["arn:aws:ecs:eu-west-1:123456789012:service/ordering-integration/ordering-api-integration"]
      },
    ]
    error_message = "The scheduler may only start and stop the given databases and update the given services."
  }
}

run "services_only_leaves_out_database_permissions" {
  command = apply

  variables {
    db_instances = {}
  }

  assert {
    condition     = length(aws_scheduler_schedule.stop_database) == 0 && length(jsondecode(aws_iam_role_policy.scheduler.policy).Statement) == 1
    error_message = "Without databases there are no database schedules and no RDS permissions."
  }
}

run "no_operator_role_by_default" {
  command = apply

  assert {
    condition     = length(aws_iam_role.operator) == 0 && output.operator_role_arn == null
    error_message = "No operator role unless operator is set."
  }
}

run "operator_role_trusts_one_repository_environment" {
  command = apply

  variables {
    operator = {
      github_repository  = "example-org/example-app"
      github_environment = "integration"
      oidc_provider_arn  = "arn:aws:iam::123456789012:oidc-provider/token.actions.githubusercontent.com"
    }
  }

  assert {
    condition     = jsondecode(aws_iam_role.operator[0].assume_role_policy).Statement[0].Condition.StringEquals["token.actions.githubusercontent.com:sub"] == "repo:example-org/example-app:environment:integration"
    error_message = "The operator role must trust exactly one repository environment."
  }

  assert {
    condition     = jsondecode(aws_iam_role.operator[0].assume_role_policy).Statement[0].Condition.StringEquals["token.actions.githubusercontent.com:aud"] == "sts.amazonaws.com"
    error_message = "The operator role must require the STS audience."
  }

  assert {
    condition = (
      contains([for statement in jsondecode(aws_iam_role_policy.operator[0].policy).Statement : statement.Sid], "StopAndStartDatabases") &&
      contains([for statement in jsondecode(aws_iam_role_policy.operator[0].policy).Statement : statement.Sid], "ScaleServices") &&
      one([for statement in jsondecode(aws_iam_role_policy.operator[0].policy).Statement : statement.Resource if statement.Sid == "ReadSchedules"]) == "arn:aws:scheduler:eu-west-1:123456789012:schedule/ordering-integration/*"
    )
    error_message = "The operator may act on the same targets and read only this group's schedules."
  }

  assert {
    condition     = alltrue([for statement in jsondecode(aws_iam_role_policy.operator[0].policy).Statement : statement.Resource != "*" if statement.Sid != "ListSchedules"])
    error_message = "Only ListSchedules, which has no resource-level permissions, may use a wildcard resource."
  }
}

run "operator_role_supports_immutable_subject_claims" {
  command = apply

  variables {
    operator = {
      github_repository    = "example-org/example-app"
      github_environment   = "integration"
      oidc_provider_arn    = "arn:aws:iam::123456789012:oidc-provider/token.actions.githubusercontent.com"
      github_immutable_ids = { owner_id = 111, repository_id = 222 }
    }
  }

  assert {
    condition     = jsondecode(aws_iam_role.operator[0].assume_role_policy).Statement[0].Condition.StringEquals["token.actions.githubusercontent.com:sub"] == "repo:example-org@111/example-app@222:environment:integration"
    error_message = "With immutable IDs the subject must use owner@id/name@id."
  }
}

run "no_targets_is_refused" {
  command = plan

  variables {
    ecs_services = {}
    db_instances = {}
  }

  expect_failures = [aws_scheduler_schedule_group.this]
}

run "rate_expression_is_refused" {
  command = plan

  variables {
    stop_schedule = "rate(1 day)"
  }

  expect_failures = [var.stop_schedule]
}

run "start_schedule_must_be_cron" {
  command = plan

  variables {
    start_schedule = {
      databases = "cron(40 7 ? * MON-FRI *)"
      services  = "at(2030-01-01T08:00:00)"
    }
  }

  expect_failures = [var.start_schedule]
}

run "zero_desired_count_is_refused" {
  command = plan

  variables {
    ecs_services = {
      api = {
        cluster_name  = "ordering-integration"
        service_name  = "ordering-api-integration"
        desired_count = 0
      }
    }
  }

  expect_failures = [var.ecs_services]
}

run "long_key_is_refused" {
  command = plan

  variables {
    db_instances = {
      "a-key-that-is-far-too-long" = "ordering-integration-postgres"
    }
  }

  expect_failures = [var.db_instances]
}

run "wildcard_operator_repository_is_refused" {
  command = plan

  variables {
    operator = {
      github_repository  = "example-org/*"
      github_environment = "integration"
      oidc_provider_arn  = "arn:aws:iam::123456789012:oidc-provider/token.actions.githubusercontent.com"
    }
  }

  expect_failures = [var.operator]
}

run "invalid_timezone_is_refused" {
  command = plan

  variables {
    timezone = "GMT+7"
  }

  expect_failures = [var.timezone]
}

run "instances_stop_and_start_with_named_schedules" {
  command = apply

  variables {
    ec2_instances = {
      proxy = { instance_id = "i-1234567890abcdef0" }
    }
  }

  assert {
    condition = (
      aws_scheduler_schedule.stop_instance["proxy"].name == "ordering-integration-stop-ec2-proxy" &&
      aws_scheduler_schedule.start_instance["proxy"].name == "ordering-integration-start-ec2-proxy"
    )
    error_message = "Instance schedules are named <group>-<stop|start>-ec2-<key>, which the operator workflow relies on."
  }

  assert {
    condition = (
      aws_scheduler_schedule.stop_instance["proxy"].target[0].arn == "arn:aws:scheduler:::aws-sdk:ec2:stopInstances" &&
      aws_scheduler_schedule.start_instance["proxy"].target[0].arn == "arn:aws:scheduler:::aws-sdk:ec2:startInstances" &&
      aws_scheduler_schedule.stop_instance["proxy"].target[0].input == "{\"InstanceIds\":[\"i-1234567890abcdef0\"]}" &&
      aws_scheduler_schedule.start_instance["proxy"].target[0].input == "{\"InstanceIds\":[\"i-1234567890abcdef0\"]}"
    )
    error_message = "The targets must call ec2:stopInstances and ec2:startInstances with the one instance ID and nothing else."
  }

  assert {
    condition     = aws_scheduler_schedule.stop_instance["proxy"].state == "ENABLED" && aws_scheduler_schedule.stop_instance["proxy"].schedule_expression == var.stop_schedule
    error_message = "Instances stop on stop_schedule."
  }

  assert {
    condition     = aws_scheduler_schedule.start_instance["proxy"].state == "DISABLED" && aws_scheduler_schedule.start_instance["proxy"].schedule_expression == "cron(0 0 1 1 ? *)"
    error_message = "With no start_schedule the instance's start schedule must exist, disabled, with an expression that has future runs."
  }

  assert {
    condition = alltrue([for schedule in concat(values(aws_scheduler_schedule.stop_instance), values(aws_scheduler_schedule.start_instance)) :
      schedule.group_name == "ordering-integration" && schedule.schedule_expression_timezone == "Europe/Dublin" && schedule.target[0].role_arn == aws_iam_role.scheduler.arn
    ])
    error_message = "Instance schedules must sit in the group, read their cron in the given time zone and use the scheduler role."
  }
}

run "instances_start_when_the_databases_start" {
  command = apply

  variables {
    ec2_instances = {
      proxy = { instance_id = "i-1234567890abcdef0" }
    }
    start_schedule = {
      databases = "cron(40 7 ? * MON-FRI *)"
      services  = "cron(55 7 ? * MON-FRI *)"
    }
  }

  assert {
    condition     = aws_scheduler_schedule.start_instance["proxy"].state == "ENABLED" && aws_scheduler_schedule.start_instance["proxy"].schedule_expression == "cron(40 7 ? * MON-FRI *)"
    error_message = "Instances start on start_schedule.databases."
  }
}

run "instances_alone_are_accepted" {
  command = apply

  variables {
    ecs_services = {}
    db_instances = {}
    ec2_instances = {
      proxy = { instance_id = "i-1234567890abcdef0" }
    }
  }

  assert {
    condition = jsondecode(aws_iam_role_policy.scheduler.policy).Statement == [
      {
        Sid      = "StopAndStartInstances"
        Effect   = "Allow"
        Action   = ["ec2:StartInstances", "ec2:StopInstances"]
        Resource = ["arn:aws:ec2:eu-west-1:123456789012:instance/i-1234567890abcdef0"]
      },
    ]
    error_message = "With instances alone, and no key, the scheduler may only start and stop those instances."
  }
}

run "scheduler_and_operator_policies_name_each_instance_and_key_exactly" {
  command = apply

  variables {
    ec2_instances = {
      batch = { instance_id = "i-0abcdef1", kms_key_arn = "arn:aws:kms:eu-west-1:123456789012:key/11111111-2222-3333-4444-555555555555" }
      plain = { instance_id = "i-0fedcba9876543210" }
      proxy = { instance_id = "i-1234567890abcdef0", kms_key_arn = "arn:aws:kms:eu-west-1:123456789012:key/11111111-2222-3333-4444-555555555555" }
      queue = { instance_id = "i-00000000000000001", kms_key_arn = "arn:aws:kms:eu-west-1:123456789012:key/mrk-1234abcd12ab34cd56ef1234567890ab" }
    }
    operator = {
      github_repository  = "example-org/example-app"
      github_environment = "integration"
      oidc_provider_arn  = "arn:aws:iam::123456789012:oidc-provider/token.actions.githubusercontent.com"
    }
  }

  assert {
    condition = jsondecode(aws_iam_role_policy.scheduler.policy).Statement == [
      {
        Sid      = "StopAndStartDatabases"
        Effect   = "Allow"
        Action   = ["rds:StartDBInstance", "rds:StopDBInstance"]
        Resource = ["arn:aws:rds:eu-west-1:123456789012:db:ordering-integration-postgres"]
      },
      {
        Sid      = "ScaleServices"
        Effect   = "Allow"
        Action   = ["ecs:UpdateService"]
        Resource = ["arn:aws:ecs:eu-west-1:123456789012:service/ordering-integration/ordering-api-integration"]
      },
      {
        Sid    = "StopAndStartInstances"
        Effect = "Allow"
        Action = ["ec2:StartInstances", "ec2:StopInstances"]
        Resource = [
          "arn:aws:ec2:eu-west-1:123456789012:instance/i-0abcdef1",
          "arn:aws:ec2:eu-west-1:123456789012:instance/i-0fedcba9876543210",
          "arn:aws:ec2:eu-west-1:123456789012:instance/i-1234567890abcdef0",
          "arn:aws:ec2:eu-west-1:123456789012:instance/i-00000000000000001",
        ]
      },
      {
        Sid    = "LetEc2DecryptVolumes"
        Effect = "Allow"
        Action = ["kms:CreateGrant"]
        Resource = [
          "arn:aws:kms:eu-west-1:123456789012:key/11111111-2222-3333-4444-555555555555",
          "arn:aws:kms:eu-west-1:123456789012:key/mrk-1234abcd12ab34cd56ef1234567890ab",
        ]
        Condition = {
          StringEquals = { "kms:ViaService" = "ec2.eu-west-1.amazonaws.com" }
          Bool         = { "kms:GrantIsForAWSResource" = "true" }
          Null = {
            "kms:EncryptionContextKeys" = "false"
            "kms:GrantOperations"       = "false"
          }
          "ForAllValues:StringEquals" = {
            "kms:EncryptionContextKeys" = ["aws:ebs:id"]
            "kms:GrantOperations"       = ["Decrypt"]
          }
        }
      },
    ]
    error_message = "The scheduler may start and stop exactly the given instances, and on their keys only let EC2 create a decrypt grant for a volume."
  }

  assert {
    condition     = slice(jsondecode(aws_iam_role_policy.operator[0].policy).Statement, 0, 4) == jsondecode(aws_iam_role_policy.scheduler.policy).Statement
    error_message = "The operator must get the scheduler's target statements, unchanged."
  }

  assert {
    condition = [for statement in jsondecode(aws_iam_role_policy.operator[0].policy).Statement : statement if statement.Sid == "DescribeInstances"] == [
      {
        Sid      = "DescribeInstances"
        Effect   = "Allow"
        Action   = ["ec2:DescribeInstances"]
        Resource = "*"
      },
    ]
    error_message = "The operator must be able to read the instances' state."
  }

  assert {
    condition     = [for statement in jsondecode(aws_iam_role_policy.operator[0].policy).Statement : statement.Sid if statement.Resource == "*"] == ["ListSchedules", "DescribeInstances"]
    error_message = "Only the two actions without resource-level permissions may use a wildcard resource."
  }
}

run "without_instances_the_operator_policy_is_unchanged" {
  command = apply

  variables {
    operator = {
      github_repository  = "example-org/example-app"
      github_environment = "integration"
      oidc_provider_arn  = "arn:aws:iam::123456789012:oidc-provider/token.actions.githubusercontent.com"
    }
  }

  assert {
    condition     = length(aws_scheduler_schedule.stop_instance) == 0 && length(aws_scheduler_schedule.start_instance) == 0
    error_message = "Without instances there are no instance schedules."
  }

  assert {
    condition = jsondecode(aws_iam_role_policy.operator[0].policy).Statement == [
      {
        Sid      = "StopAndStartDatabases"
        Effect   = "Allow"
        Action   = ["rds:StartDBInstance", "rds:StopDBInstance"]
        Resource = ["arn:aws:rds:eu-west-1:123456789012:db:ordering-integration-postgres"]
      },
      {
        Sid      = "ScaleServices"
        Effect   = "Allow"
        Action   = ["ecs:UpdateService"]
        Resource = ["arn:aws:ecs:eu-west-1:123456789012:service/ordering-integration/ordering-api-integration"]
      },
      {
        Sid      = "ListSchedules"
        Effect   = "Allow"
        Action   = ["scheduler:ListSchedules"]
        Resource = "*"
      },
      {
        Sid      = "ReadSchedules"
        Effect   = "Allow"
        Action   = ["scheduler:GetSchedule"]
        Resource = "arn:aws:scheduler:eu-west-1:123456789012:schedule/ordering-integration/*"
      },
      {
        Sid      = "DescribeDatabases"
        Effect   = "Allow"
        Action   = ["rds:DescribeDBInstances"]
        Resource = ["arn:aws:rds:eu-west-1:123456789012:db:ordering-integration-postgres"]
      },
      {
        Sid      = "DescribeServices"
        Effect   = "Allow"
        Action   = ["ecs:DescribeServices"]
        Resource = ["arn:aws:ecs:eu-west-1:123456789012:service/ordering-integration/ordering-api-integration"]
      },
    ]
    error_message = "A caller that passes no instance must get the operator policy it had before instances were supported."
  }
}

run "long_instance_key_is_refused" {
  command = plan

  variables {
    ec2_instances = {
      "a-key-that-is-far-too-long" = { instance_id = "i-1234567890abcdef0" }
    }
  }

  expect_failures = [var.ec2_instances]
}

run "malformed_instance_id_is_refused" {
  command = plan

  variables {
    ec2_instances = {
      proxy = { instance_id = "i-1234567890abcdef0/*" }
    }
  }

  expect_failures = [var.ec2_instances]
}

run "wildcard_instance_id_is_refused" {
  command = plan

  variables {
    ec2_instances = {
      proxy = { instance_id = "*" }
    }
  }

  expect_failures = [var.ec2_instances]
}

run "key_alias_arn_is_refused" {
  command = plan

  variables {
    ec2_instances = {
      proxy = { instance_id = "i-1234567890abcdef0", kms_key_arn = "arn:aws:kms:eu-west-1:123456789012:alias/ordering" }
    }
  }

  expect_failures = [var.ec2_instances]
}

run "wildcard_key_arn_is_refused" {
  command = plan

  variables {
    ec2_instances = {
      proxy = { instance_id = "i-1234567890abcdef0", kms_key_arn = "arn:aws:kms:eu-west-1:123456789012:key/*" }
    }
  }

  expect_failures = [var.ec2_instances]
}
