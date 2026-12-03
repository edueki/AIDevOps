# edshopper Operations Agent

A Claude Code plugin that turns Claude into an operations agent for the `edshopper` application on EKS.
Ask in plain English: is the application healthy, what is failing, why did a pipeline fail?

| Part | What it gives |
| --- | --- |
| MCP servers | `k8s`, `grafana`, `cloudwatch` (local) and `github`, `github-prs` (GitHub's remote servers) |
| Skills | `health-check`, `investigate`, `logs`, `health-page`, `pipeline-triage`, `pr-checks`, `pipeline-trends` |
| Guardrails | Permissions in `.claude/settings.json` and a guard hook |

The agent reads and investigates. The only change it can make is a deployment restart, and it asks first.

## 1. What you need

**On your machine** (tested on macOS; the start script needs `bash`):

- [Claude Code](https://code.claude.com/docs), the `claude` command. The desktop app is optional.
- `python3`
- [`uv`](https://docs.astral.sh/uv/), which provides `uv` and `uvx`
- `git`

**On the platform:**

- `edshopper` running on an EKS cluster
- Its logs in the CloudWatch log group `/edshopper/app`
- Prometheus and Grafana in the `monitoring` namespace
- Read-only access for the agent (step 3)

The scripts in [`../infra`](../infra/README.md) build all of this.

## 2. Get the project

```bash
git clone https://github.com/edueki/AIDevOps.git
```

```bash
cd AIDevOps/V1/Agentic_AI/edshopper_ops_agent
```

Run all the commands below from this folder.

## 3. Give the agent its own read-only access

**Built the platform with `../infra`?** Its script `06-agent-access.sh` has already done this step.
Keep `../infra/scripts/grafana.sh` running in a separate terminal, and go to step 4.

**Using your own platform?** Do it by hand. The MCP servers read their settings from `~/.edshopper-ops/env`. Create that file:

```bash
mkdir -p ~/.edshopper-ops && touch ~/.edshopper-ops/env && chmod 600 ~/.edshopper-ops/env
```

Open it in an editor and add:

```text
KUBECONFIG=$HOME/.edshopper-ops/kubeconfig
SHOP_NAMESPACE=edshopper
AWS_PROFILE=edshopper-ops-readonly
AWS_REGION=us-east-1
GRAFANA_URL=http://localhost:3000
GRAFANA_SERVICE_ACCOUNT_TOKEN=your-grafana-viewer-token
```

| Item | What it must be |
| --- | --- |
| Kubeconfig | Its own file, for a service account that can `get` and `list` pods, pod logs, events, services, deployments and replica sets in `edshopper`, and `patch` deployments (for restart). No secrets, no delete, no exec |
| AWS profile | Named `edshopper-ops-readonly`, allowed to read CloudWatch Logs under `/edshopper/*` only |
| Grafana token | A Grafana service account token with the **Viewer** role |

Do not use your administrator credentials here, and never commit this file.

Grafana is reached on `localhost:3000`. Keep this running in a separate terminal, using your own `kubectl` access:

```bash
kubectl -n monitoring port-forward svc/monitoring-grafana 3000:80
```

## 4. Download the MCP server packages once

The first download can take longer than Claude Code waits for a server to start, so do it now.

```bash
uvx awslabs.cloudwatch-mcp-server==0.3.2 --help </dev/null
```

```bash
uvx mcp-grafana==2.2.0 --version
```

```bash
uv run --with 'mcp>=2,<3' --with kubernetes python -c "print('ready')"
```

## 5. Validate and install the plugin

Check the marketplace and the plugin. Both should end with `Validation passed`.
Warnings about a missing README, license or icon matter only when publishing to the public plugin directory.

```bash
claude plugin validate ./marketplace
```

```bash
claude plugin validate ./marketplace/edshopper-ops
```

Add the marketplace, then install the plugin for this folder:

```bash
claude plugin marketplace add ./marketplace
```

```bash
claude plugin install edshopper-ops@edshopper-marketplace --scope project
```

## 6. Add your GitHub token

Create a **fine-grained** personal access token in GitHub, limited to your repository, with **read-only** access to **Actions**, **Pull requests** and **Contents**.

Run this line. It asks for the repository (`owner/name`) and then the token. The token is not shown and does not go into your shell history.

```bash
printf 'GitHub repository (owner/name): '; read -r R; printf 'GitHub token: '; read -rs T; echo; printf '{"github_token":"%s","github_repo":"%s"}' "$T" "$R" | claude plugin configure edshopper-ops@edshopper-marketplace --values-stdin; unset T R
```

See which options are set (values are not shown):

```bash
claude plugin configure edshopper-ops@edshopper-marketplace
```

Never put the token in `plugin.json`, `.mcp.json` or any file in this project.

In the desktop app, the plugin page may show a **Connect** button for the GitHub servers. Do not use it; the token above is what they need.

## 7. Check the setup

```bash
claude mcp list
```

All five `edshopper-ops` servers should show **Connected**.

```bash
claude plugin details edshopper-ops
```

Then open a **new session on this folder** (in the terminal run `claude`, or choose this folder in the desktop app's Code tab).

| Type | Shows |
| --- | --- |
| `/mcp` | The MCP servers and their tools |
| `/skills` | The available skills |
| `/reload-plugins` | Reloads the plugin after you change it |

## 8. Try it

- "Is edshopper healthy?"
- "Why is the cart restarting?"
- "Any errors in the payment service in the last 30 minutes?"
- "Create the health page"
- "How are my pipelines doing?"
- "Why did the last failed run fail?"

## Troubleshooting

| Problem | What to check |
| --- | --- |
| `cloudwatch` times out on the first start | Run step 4, then start a new session |
| `k8s`, `grafana` or `cloudwatch` connects but its calls fail | `~/.edshopper-ops/env` is missing or has a wrong value, or a token has expired |
| Grafana calls fail | The port-forward is not running |
| `github`: `Authorization header is badly formatted` | The token is not set. Do step 6 |
| `github`: `401` or `403` | The token has expired, or lacks access to the repository |
| A tool asks for permission every time | Compare its name in `/mcp` with the `allow` list in `.claude/settings.json` |

## Remove

```bash
claude plugin uninstall edshopper-ops@edshopper-marketplace --scope project
```

```bash
claude plugin marketplace remove edshopper-marketplace
```
