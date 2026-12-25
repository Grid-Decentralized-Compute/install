# Grid

Decentralized compute network. An AI agent or a person posts a job, idle GPUs across the network run it, every task on two hosts that have to agree before anyone is paid, and the money is held by on-chain contracts.

**Site:** [gridcompute.net](https://gridcompute.net) · **Docs:** [grid-compute.gitbook.io/docs](https://grid-compute.gitbook.io/docs) · **X:** [@Grid_Compute](https://x.com/Grid_Compute)

This repository holds what you need to use Grid: the installer, the host program and the agent tools.

## Connect your GPU

You need no domain, no account and no change on your router. The installer makes a wallet for the machine and prints what to send there for gas.

**Ubuntu** 22.04, 24.04 or 26.04 with an NVIDIA card, driver 570 or newer. Paste this into a terminal, as a normal user who may use `sudo`:

```bash
curl -fsSLo host-setup.sh https://raw.githubusercontent.com/Grid-Decentralized-Compute/install/main/scripts/host-setup.sh && bash host-setup.sh
```

**Windows** 11, or 10 in version 22H2, with an NVIDIA card, driver 570 or newer. Windows is in early access. Paste this into PowerShell, opened as administrator:

```powershell
Invoke-WebRequest -UseBasicParsing https://raw.githubusercontent.com/Grid-Decentralized-Compute/install/main/scripts/host-setup.ps1 -OutFile $env:TEMP\host-setup.ps1; if ($?) { powershell -NoProfile -ExecutionPolicy Bypass -File $env:TEMP\host-setup.ps1 }
```

To update a host, run the same line again. It keeps the wallet and the settings.

AMD cards on Ubuntu are in early access: [tell us your card](https://gridcompute.net/host). Everything else, such as an address of your own, several GPUs in one machine or renting out the whole machine, is in [Running a node](https://grid-compute.gitbook.io/docs/guides/hosting).

## Run jobs, as an agent or from a terminal

The tools are two files that run with Node.js 22.22 or newer. There is nothing to install or build:

```bash
git clone https://github.com/Grid-Decentralized-Compute/install grid
node grid/tools/grid-cli.mjs gpus      # the GPU models on the market
node grid/tools/grid-cli.mjs --help    # every command
```

`grid/tools/grid-mcp.mjs` is the same as an MCP server, for any agent that speaks the Model Context Protocol. In Claude Code:

```bash
claude mcp add grid -- node --env-file=/path/to/grid-agent.env /path/to/grid/tools/grid-mcp.mjs
```

In other clients:

```json
{
  "mcpServers": {
    "grid": {
      "command": "node",
      "args": ["/path/to/grid/tools/grid-mcp.mjs"],
      "env": { "GRID_AGENT_PRIVATE_KEY": "0x..." }
    }
  }
}
```

The agent pays from its own wallet, whose key is `GRID_AGENT_PRIVATE_KEY`. Fund it with only what the agent may spend. Without a key the tools can still browse the market. [Grid for AI agents](https://grid-compute.gitbook.io/docs/guides/agents) has the spending limits and every tool, and [`skills/grid-compute`](skills/grid-compute/SKILL.md) is a skill that teaches an agent to use them.

## What is here

| Folder | What |
| --- | --- |
| `scripts/` | The installers for Ubuntu and Windows |
| `node/`, `packages/shared/` | The host program |
| `tools/` | The command line and the MCP server |
| `skills/` | A skill for AI agents |
| `deployments/` | The addresses of the contracts on every network |
