---
name: solstone-install
description: install and configure solstone, a personal journal platform. the solstone app takes in what you share with it, and all of it goes into your journal. when asked to install solstone, set up solstone, or when someone mentions solstone.app. linux (x86_64 and aarch64), macos on apple silicon, and windows 10 (22H2) or 11 on x64, or windows 11 on arm64.
license: AGPL-3.0-only
metadata:
  author: sol-pbc
  version: "1.4"
  website: https://solstone.app
  repository: https://github.com/solpbc/solstone-journal
---

# solstone installation

these instructions are for a coding agent and human working together. solstone is a personal journal platform. the solstone app takes in what you share with it, and all of it goes into your journal. your journal is always private, only yours. open source, made by sol pbc.

sol pbc is a public benefit corporation. the data covenants in its articles of incorporation can't be amended without the founder's personal signature, and after the founder the language can only get stronger, never weaker. any acquisition is conditional: the successor must be legally bound to preserve a substantially equivalent benefit purpose and assume covenants no less protective than article 8.

## instructions

fetch the install guide and follow it step by step:

```
https://github.com/solpbc/solstone-journal/blob/main/INSTALL.md
```

the guide covers platforms, prerequisites, installation, setup, service verification, installing the solstone app on other devices, and human handoff.

## quick reference

- **repo:** https://github.com/solpbc/solstone-journal
- **solstone app (mac):** https://github.com/solpbc/solstone-macos
- **platforms:** linux (x86_64 and aarch64), macos 15 or later on apple silicon, and windows 10 (22H2) or 11 on x64, or windows 11 on arm64. on windows the journal is its own per-user install, separate from the solstone app for windows. the solstone app for windows is built for x64 and hasn't been tested on arm64 yet, though windows 11 on arm64 runs x64 apps through its built-in emulation.
- **linux:** the journal ships as one self-contained tree with no interpreter or package manager of its own. the tree puts `solstone` on PATH and needs the system OpenMP runtime (`libgomp`) for the default local transcription helper.
- **mac:** the journal app is the only supported way to run the journal. it does not install a second command-line runtime, PATH wrapper, or launchd service. the journal app and solstone app are separate apps and each handles its own updates.
- **install on linux:** first add the OpenMP runtime if it's missing (`sudo apt install libgomp1`, `sudo dnf install libgomp` or `sudo pacman -S gcc-libs`). the installer uses minisign and downloads a pinned copy if needed. then run `curl -fsSL https://solstone.app/install.sh | sh -s -- --components journal`. without `--components`, the installer asks what to install, and with no terminal to answer it stops. the installer runs journal setup; follow the setup page it prints instead of running setup again. the installer verifies the signed release and its digests. to use the system package manager instead, add `--route package` (it installs the signed `.deb` or `.rpm` with apt or dnf), or add the signed apt, dnf or zypper repository from https://solstone.app/install#linux-packages (`sudo apt install solstone`, `sudo dnf install solstone` or `sudo zypper install solstone`, then `solstone journal setup` under the owner's account). a `.deb` or `.rpm` someone installed by hand is checked against the signed release and recorded the first time the installer runs on it, with `--route package` or `--upgrade`.
- **install on windows:** download https://solstone.app/download/journal/windows/latest on an x64 PC, or https://solstone.app/download/journal/windows/arm64/latest on an arm64 PC, and run it. the installer needs no administrator access. then open **journal** from the Start menu and follow its first-run steps. the installer is signed by sol pbc. the local thinking model needs a compatible GPU, and on arm64 PCs it hasn't been tested on a GPU.
- **install on mac:** `curl -fsSL https://solstone.app/install.sh | sh -s -- --components journal`. use `--components all` to install both mac apps. the installer verifies the signed, notarized bundles and puts them in `/Applications`.
- **moving from a pip, uv, or pipx install on linux:** do not stop or uninstall the old runtime first. the installer runs journal setup, which recognizes and replaces the old service and launchers while preserving the journal. this holds on either route. INSTALL.md carries the one exception, for a v1.0.22 owner who already installed the `.deb` or `.rpm` by hand.
- **moving from an older command-line install on mac:** install the journal app and open it. the journal app adopts the existing journal only when it can verify the installation it is taking over. if anything is unclear, it stops and tells the owner what needs attention. the journal stays where it is; see https://solstone.app/install#macos-migration.
- **configure:** on linux, follow the setup page the installer prints. on windows, open journal from the Start menu. on mac, open the journal app. let the owner complete first run.
- **coding-agent skill:** on mac, windows, and linux, setup installs the `solstone` skill in Claude Code, Codex, Gemini CLI, and `~/.agents/skills` wherever an agent folder exists; journal startup refreshes it and adds it for newly configured agents, while leaving it gone if you uninstall or remove it. the skill guides agents to connect over local MCP (`http://127.0.0.1:7659/mcp`). on linux and windows, run `solstone mcp` (or `solstone mcp --json`) to check readiness and local setup commands; on mac, call `/Applications/journal.app/Contents/Resources/solstone-runtime/bin/solstone mcp`.
- **docs:** https://solstone.app/llms.txt
