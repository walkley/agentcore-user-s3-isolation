# 基于 Amazon Bedrock AgentCore 实现按用户 S3 数据隔离

多用户共享同一个 AI Agent 时，数据隔离是绕不开的问题。Agent 如果拥有宽泛的 S3 权限，那么 Agent 自动生成的代码、或者用户上传的恶意代码，都有可能越权访问其他用户的文件。而 AgentCore Runtime 的执行角色（execution role）是所有会话共用的，没办法在 S3 前缀级别做按用户区分。

本示例用 OIDC Web Identity Federation 来解决这个问题。核心思路是：不靠应用代码做权限校验（Agent 代码本身就不可信），而是把访问控制完全交给 IAM。用户通过 Cognito 登录拿到 ID Token，Agent 再用这个 Token 向 STS 换取临时凭证——这组凭证被 IAM 策略变量 `${issuer:sub}` 限定，只能访问该用户自己的 S3 前缀（`s3://bucket/<user-sub>/*`）。同时，Runtime 执行角色本身不带任何 S3 权限，从根本上杜绝了绕过联合身份认证的可能。

## 架构

```
用户 ──► Cognito (OIDC) ──► ID Token (sub claim)
                                  │
                                  ▼
              AgentCore Runtime (agent.py)
                                  │
                  AssumeRoleWithWebIdentity
                                  │
                                  ▼
                STS ──► 限定范围的临时凭证
                            │
                            ▼
                  S3: s3://bucket/<user-sub>/*
```

1. 用户通过 Cognito 登录，拿到包含 `sub` 声明的 ID Token。
2. Agent 用这个 Token 调用 `AssumeRoleWithWebIdentity`。这个 API 不要求调用方有 IAM 权限，STS 会直接用目标角色的信任策略来验证 JWT。
3. STS 返回临时凭证，通过 IAM 策略变量 `${issuer:sub}` 将访问范围限定在 `s3://bucket/<user-sub>/*`。
4. Runtime 执行角色没有 S3 权限，无法绕过联合身份认证。

## 涉及的 AWS 服务

- [Amazon Bedrock AgentCore](https://docs.aws.amazon.com/bedrock/latest/userguide/agentcore.html) — Agent 运行时
- [Amazon Cognito](https://docs.aws.amazon.com/cognito/) — OIDC 身份提供商
- [AWS IAM](https://docs.aws.amazon.com/iam/) — OIDC Provider、角色与按用户 S3 策略
- [Amazon S3](https://docs.aws.amazon.com/s3/) — 用户数据存储
- [AWS STS](https://docs.aws.amazon.com/STS/latest/APIReference/) — Web 身份联合

## 前提条件

- Python 3.10+
- [uv](https://docs.astral.sh/uv/)（Python 包管理器）
- [AWS CLI](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html)，需要有创建 IAM 角色、Cognito 用户池、S3 桶和 CloudFormation 堆栈的权限
- [Bedrock AgentCore starter toolkit](https://docs.aws.amazon.com/bedrock/latest/userguide/agentcore-starter-toolkit.html) 会在 `uv sync` 时自动安装

## 快速开始

```bash
# 安装依赖
uv sync

# 部署基础设施、Agent 和测试用户
./1-deploy.sh us-east-1

# 跑隔离测试
./2-test.sh us-east-1
```

## 测试场景

| # | 测试 | 操作 | 预期结果 |
|---|------|------|----------|
| 1 | Alice 写文件 | `put` | ✅ 成功 |
| 2 | Bob 写文件 | `put` | ✅ 成功 |
| 3 | Alice 读自己的文件 | `get` | ✅ 成功 |
| 4 | Alice 列出自己的文件 | `list` | ✅ 只能看到自己的 |
| 5 | Alice 读 Bob 的文件 | `get_raw` | ❌ AccessDenied |
| 6 | Bob 读 Alice 的文件 | `get_raw` | ❌ AccessDenied |

测试 1–4 的 `put`/`get`/`list` 操作会自动把 S3 key 拼到当前用户的 `sub` 前缀下。测试 5–6 用的是 `get_raw`——这个操作故意不做路径校验，直接传任意 S3 key，用来证明即使应用层不拦截，IAM 策略里的 `${issuer:sub}` 也能在 AWS 层面把越权访问挡住。

## 清理

```bash
./3-cleanup.sh us-east-1
```

## 项目结构

```
├── agent.py                # Agent 代码（部署到 AgentCore Runtime）
├── template.yaml           # CloudFormation 模板（Cognito、S3、IAM）
├── pyproject.toml          # Python 项目配置（uv）
├── 1-deploy.sh             # 部署基础设施、Agent 和测试用户
├── 2-test.sh               # 验证按用户 S3 隔离
└── 3-cleanup.sh            # 清理所有 AWS 资源
```

## 安全

详见 [CONTRIBUTING](CONTRIBUTING.md#security-issue-notifications)。

## 许可证

本项目采用 MIT-0 许可证，详见 [LICENSE](LICENSE)。
