# Must-know commands

Run the terminal commands from the `edshopper_ops_agent` folder. Full setup is in [README.md](README.md).

## In the terminal

| Command | What it does |
| --- | --- |
| `claude` | Starts a session on this folder |
| `claude plugin marketplace add ./marketplace` | Adds the local marketplace |
| `claude plugin install edshopper-ops@edshopper-marketplace --scope project` | Installs the plugin |
| `claude plugin validate ./marketplace/edshopper-ops` | Checks the plugin for mistakes |
| `claude plugin list` | Lists installed plugins |
| `claude plugin details edshopper-ops` | Shows its skills, hooks and MCP servers |
| `claude plugin configure edshopper-ops@edshopper-marketplace` | Shows which settings, such as the GitHub token, are set |
| `claude mcp list` | Shows each MCP server and whether it connected |
| `claude plugin uninstall edshopper-ops@edshopper-marketplace --scope project` | Removes the plugin |

## Inside a session

| Type | What it does |
| --- | --- |
| `/mcp` | Shows the MCP servers and their tools |
| `/skills` | Lists the skills |
| `/reload-plugins` | Loads your changes to the plugin |
