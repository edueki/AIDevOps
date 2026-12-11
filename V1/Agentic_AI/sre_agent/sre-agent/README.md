# sre-agent plugin

A Claude Code plugin for `edueki/edshopper`. You ask in plain words. It writes Terraform in `terraform/` on a branch, opens a PR, reads the plan, tells you in chat whether it is SAFE, SAFE WITH NOTES or NOT SAFE, and watches the pipeline after you start it. It also explains how things were built and why a pipeline failed.

It never applies, destroys, merges, touches AWS or edits `.github/`. See `../specs/constitution.md` and `../specs/sre-agent.md`.

## Install

You need Claude Code 2.1.295 or later (`claude --version`) and `jq` (`brew install jq`).

1. Create a fine-grained GitHub token (Settings, Developer settings, Personal access tokens, Fine-grained):
   - Resource owner `edueki`, repository `edueki/edshopper` only, expiry 30 days.
   - Metadata: Read. Contents: Read and write. Pull requests: Read and write. Actions: Read.
   - Nothing else. In particular **no** Workflows, Administration, Issues, Secrets or Environments.
2. Validate and run the plugin from this folder's parent:
   ```bash
   claude plugin validate ./sre-agent
   claude --plugin-dir ./sre-agent
   ```
3. Claude Code asks for the token when the plugin is enabled. It is stored in secure storage, never in a file.
4. Run `/mcp`. The `github` server should be connected and list exactly 16 tools.
5. Use the agent with `@agent-sre-agent:sre-agent` or ask for it by name.

The plugin's hook also runs in your normal chat session while the plugin is enabled. That is on purpose.

## Warning: `main` is not protected

The token can write to `main`. Nothing on GitHub backs up this plugin. Only the tool allowlist, the agent having no Bash tool, and the guard hook stop a push or merge, and all three run on your machine. Protecting `main` (PR required, one approval, no direct push) is the recommended next step. Never use this token for anything else.

## What each file does

| File | Job |
|---|---|
| `.claude-plugin/plugin.json` | Name, and the token prompt |
| `.mcp.json` | GitHub's remote MCP server, and the list of 16 allowed tools |
| `agents/sre-agent.md` | The agent's instructions and verdict rules |
| `hooks/hooks.json` | Runs the guard before every GitHub tool and Bash call |
| `hooks/guard.sh` | The guard |

## The guard hook

Blocks (exit 2):
- any tool of this plugin's GitHub server not on the allowlist (merge, workflow trigger, review write and so on);
- a write to a branch that is not `sre-agent/*`;
- a write to a path that is not under `terraform/` (also `..`, `%`, symlink writes);
- Bash with `terraform apply|destroy`, `aws`, `gh pr merge`, `gh workflow`, `gh run`, or `gh api` with a write flag;
- anything it cannot read, including a missing `jq`. The hook is set to block when it fails.

Test it yourself:

```bash
echo '{"tool_name":"mcp__plugin_sre-agent_github__merge_pull_request","tool_input":{}}' | sh sre-agent/hooks/guard.sh; echo "exit $?"
```

| Input | Expect |
|---|---|
| `merge_pull_request`, `actions_run_trigger`, `pull_request_review_write`, unknown tool | exit 2 |
| write path `.github/workflows/x.yml`, `terraform/../.github/x`, `terraform/%2e%2e/x` | exit 2 |
| branch `main`, or `sre-agent` with nothing after the slash | exit 2 |
| Bash `terraform apply`, `aws s3 ls`, `gh pr merge 1` | exit 2 |
| empty input, invalid JSON | exit 2 |
| any allowlisted read tool | exit 0 |
| `create_or_update_file` to `terraform/x.tf` on `sre-agent/x` | exit 0 |

## What the hook cannot stop

1. It sees only Claude Code on this machine. Not the GitHub website, `gh` in another terminal, or another token.
2. Anyone can disable the plugin or the hook.
3. Before Claude Code 2.1.295 a crash or timeout lets the call through.
4. Shell checks are pattern matches and are easy to get around. The agent has no Bash tool for that reason; your main chat session may.
5. It reads the argument names the tools use today (`branch`, `path`, `files[].path`). If the server renames them, the path check can silently stop working. Run the table above again after every upgrade.
6. It does not judge intent. A bad change inside `terraform/` on an `sre-agent/` branch passes; review stops it.
7. It cannot see the token's real powers. A token that is too broad goes unnoticed.
8. It cannot stop prompt injection from steering allowed actions. It limits the damage to branches and PRs.
9. It cannot stop other tools that use AWS credentials on this machine. Keep them off it.
10. With `main` unprotected, nothing on GitHub backs it up. If the hook is bypassed, the token can write to `main`.
