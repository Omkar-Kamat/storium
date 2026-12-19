# MCP Server Setup (`storage_keeper`)

This document records the Model Context Protocol (MCP) servers configured for **Storium** (`storage_keeper`) in Antigravity (`~/.gemini/config/mcp_config.json`), their access scopes, and verification results.

> **Security:** Never commit tokens or secrets to this repository. Any secret values belong only in `~/.gemini/config/mcp_config.json` (outside the repository) or in gitignored local files (`.env`, `.env.*`, `*.secret`, `secrets.*`, `mcp_secrets.json`).

---

## 1. Dart and Flutter (`dart`)

### Configuration

Added to `~/.gemini/config/mcp_config.json`:

```json
"dart": {
  "command": "/home/rythm/flutter/bin/dart",
  "args": [
    "mcp-server"
  ]
}
```

### Access Scope

- Exposes Dart and Flutter tooling (`dart and flutter tooling` v`1.2.2`) over stdio:
  - Code & package inspection: `rip_grep_packages`, `read_package_uris`, `pub`, `pub_dev_search`
  - Running app & debugging: `dtd`, `vm_service`, `widget_inspector`, `get_runtime_errors`, `hot_reload`, `hot_restart`, `flutter_driver_command`
  - Workspace-scoped analysis/testing (`analyze_files`, `run_tests`, etc.) when the MCP client supplies workspace roots.
- Scoped to the Dart/Flutter SDK at `/home/rythm/flutter` and the active workspace roots.

### Test Call & Result

- **Test:** Direct stdio JSON-RPC `initialize` (with `roots.listChanged: true`) + `tools/list` against `/home/rythm/flutter/bin/dart mcp-server`.
- **Result:** Passed. Server identified as `dart and flutter tooling` (`1.2.2`) and returned 11 active tools (`rip_grep_packages`, `read_package_uris`, `dtd`, `get_runtime_errors`, `hot_restart`, `hot_reload`, `widget_inspector`, `flutter_driver_command`, `vm_service`, `pub_dev_search`, `pub`).
- **Note:** Reload Antigravity / MCP servers in **Additional Options (...) > MCP Servers** for the new `dart` server to appear in new or refreshed sessions.

---

## 2. GitHub (`github`)

### Configuration

Configured in `~/.gemini/config/mcp_config.json`:

```json
"github": {
  "command": "npx",
  "args": [
    "-y",
    "@modelcontextprotocol/server-github"
  ],
  "env": {
    "GITHUB_PERSONAL_ACCESS_TOKEN": ""
  }
}
```

### Access Scope

- Accesses GitHub repositories, issues, pull requests, branches, and commits via `@modelcontextprotocol/server-github`.
- Currently `GITHUB_PERSONAL_ACCESS_TOKEN` is empty (`""`), so only unauthenticated read access to public repositories is available. Opening pull requests requires setting a token in `~/.gemini/config/mcp_config.json`.

### Creating a Minimum-Privilege Token

1. Open GitHub: **Settings → Developer settings → Personal access tokens → Fine-grained tokens** (`https://github.com/settings/personal-access-tokens/new`).
2. Set **Repository access** to **Only select repositories** → `Omkar-Kamat/storium`.
3. Grant the minimum **Repository permissions**:
   - **Issues:** Read-only
   - **Pull requests:** Read and write
   - **Contents:** Read-only *(or Read and write only if pushing branches via MCP instead of local `git`)*
   - **Metadata:** Read-only *(required by default)*
4. Paste the generated token into `GITHUB_PERSONAL_ACCESS_TOKEN` inside `~/.gemini/config/mcp_config.json` (never into the repository).

### Test Call & Result

- **Test:** `call_mcp_tool` → `github:list_issues` with `{"owner": "Omkar-Kamat", "repo": "storium", "state": "open", "per_page": 5}`.
- **Result:** Passed. Returned `[]` (0 open issues on `Omkar-Kamat/storium`).

---

## 3. Project Filesystem (`filesystem`)

### Configuration

Updated in `~/.gemini/config/mcp_config.json` to restrict access strictly to `/home/rythm/Desktop/storium`:

```json
"filesystem": {
  "command": "npx",
  "args": [
    "-y",
    "@modelcontextprotocol/server-filesystem",
    "/home/rythm/Desktop/storium"
  ]
}
```

### Access Scope

- Read, write, edit, search, and directory-listing operations strictly within `/home/rythm/Desktop/storium` and its subdirectories.
- All paths outside `/home/rythm/Desktop/storium` are denied by the server.

### Test Call & Result

- **Test:** Direct stdio JSON-RPC `initialize` + `tools/call` (`list_allowed_directories`) on `npx -y @modelcontextprotocol/server-filesystem /home/rythm/Desktop/storium`.
- **Result:** Passed. Returned:
  ```text
  Allowed directories:
  /home/rythm/Desktop/storium
  ```
- **Note:** Reload Antigravity / MCP servers so active sessions pick up the updated `/home/rythm/Desktop/storium` root instead of the previous `/home/rythm/Desktop/prototype` process.

---

## 4. Documentation Lookup (`context7`)

### Configuration

Configured in `~/.gemini/config/mcp_config.json`:

```json
"context7": {
  "url": "https://mcp.context7.com/mcp"
}
```

### Access Scope

- Connects via Streamable HTTP to Context7 (`https://mcp.context7.com/mcp`) for public library and SDK documentation (`resolve-library-id`, `query-docs`).
- Has no access to local files, environment variables, or private repositories.

### Test Call & Result

- **Test:** `call_mcp_tool` → `context7:resolve-library-id` with `{"libraryName": "flutter", "query": "WidgetTester pumpWidget"}`.
- **Result:** Passed. Returned official Flutter documentation library IDs including `/websites/api_flutter_dev`, `/websites/flutter_dev`, `/flutter/website`, and `/flutter/packages`.
