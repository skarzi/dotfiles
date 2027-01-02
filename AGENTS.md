# AI Agent Guide for `dotfiles`

This document provides context, architectural decisions, and operational
workflows for AI agents working on this `dotfiles` repository.

## 1. Project Context & Philosophy

- **Primary OS:** macOS.
- **Secondary OS:** Linux (Debian) - legacy support exists but macOS is the
  driver.
- **Core Philosophy:** "Design First". Automation should be robust, tested,
  and linted.
- **Current Phase:** Active migration from Vim (Vimscript) to Neovim (Lua).

## 2. Architecture & Stack

### Shell Environment

- **Shell:** Bash (assumes Bash 5.3+ features).
- **Management:** `.bashrc` sources modular files.
- **Scripts:** Located in `bin/`.
- **Testing:** `shellspec`, in `spec/`. Rules are in
  [`spec/AGENTS.md`](spec/AGENTS.md).

### Editor Configuration

- **Legacy:** `.vim/` (Vimscript, Vundle). *Maintenance mode only.*
- **Modern (Active):** `nvim/` (Lua, Lazy.nvim). *Primary development target.*

### Window Management

- **macOS:** `yabai` (tiling window manager) + `Karabiner-Elements` (hotkeys).
- **Linux:** `i3` (legacy configs in `.i3/`).

## 3. Directory Structure Map

- `bin/`: Utility scripts, split by platform: common scripts directly in
  `bin/`, macOS-only in `bin/darwin/`, Linux-only in `bin/linux/`.
  `bin/history.sh` is the exception: sourced from `.bashrc`, errors when
  executed.
- `spec/`: ShellSpec tests. Rules are in [`spec/AGENTS.md`](spec/AGENTS.md).
- `nvim/`: Neovim configuration (symlinked to `~/.config/nvim`).
- `.vim/`: Vim configuration (symlinked to `~/.vim`).
- `.tmux/`: Tmux configuration and session management.
- `.github/`: CI workflows and Dependabot config.
- `git/`: Global git configuration and ignores.
- `.agents/`: Configuration and guides for AI agents.
- `mise-tasks/`: Mise file tasks (linting).
- `chezmoi/dot_agents/skills/`: Canonical agent skills (agentskills.io spec).
  Installed to `~/.agents/skills/` via chezmoi; symlinked into Claude Code.

## 4. Operational Workflows

### Verification & Quality Assurance (Mandatory!)

**CRITICAL:** Agents **must** verify **all** changes by running linters and tests.
A task is NOT complete until all checks pass.

**Recommended Workflow:**

1. Make changes.
2. Run the appropriate `mise` task or `pre-commit` to verify.
3. Fix any reported issues.
4. Repeat until clean.

**Common Tasks:**

| Goal | Command | Notes |
| :--- | :--- | :--- |
| **Apply Dotfiles** | `mise run chezmoi:apply` | Prompts only on conflicts |
| **Run Everything** | `mise run all` | **Required** Runs linters and tests |
| **Run Pre-commit** | `pre-commit run --all-files` | Alt: `mise run all` |
| **Run Tests** | `mise run test` | Runs `shellspec` tests in `spec/` |
| **Lint/Fix All** | `mise run lint-fix` | Runs all linters (alias: `lint`) |
| **Lint/Fix Shell** | `mise run lint:shell` | Uses `shellcheck` and `shfmt` |
| **Lint/Fix Lua** | `mise run lint:lua` | Uses `selene` and `stylua` |
| **Lint/Fix Markdown** | `mise run lint:markdown` | Uses `markdownlint-cli2` |
| **Lint/Fix Objective-C** | `mise run lint:objective-c` | Uses `clang-format` |
| **Lint YAML** | `mise run lint:yaml` | Uses `yamllint` |

**Targeting Specific Files:**
Most lint tasks accept arguments to run on specific files to save time:

```bash
mise run lint:markdown AGENTS.md
mise run lint:shell bin/my_script.sh
```

### Neovim Migration Rules

Refer to `nvim/vim-to-neovim-migration-plan.md` for specific architectural decisions.

### Dependency Management

1. Install all local development dependencies listed in [`README.md`](README.md).
2. Run `mise trust && mise run install` to set up the environment.

## 5. Style & Conventions

- **Commits:** Follow Conventional Commits
  (e.g., `feat(nvim): add lsp`, `fix(bash): correct history path`).
  Validated by `commitlint` on `commit-msg` git hook.
- **Shell:** Follow [`.agents/bash-styleguide.md`](.agents/bash-styleguide.md).
- **Chezmoi:** Follow [`.agents/chezmoi-styleguide.md`](.agents/chezmoi-styleguide.md).
  Includes guidelines for encryption and secret management.
- **Git aliases:** Follow
  [`.agents/git-aliases-styleguide.md`](.agents/git-aliases-styleguide.md).
- **Lua:** Follow [`.agents/lua-styleguide.md`](.agents/lua-styleguide.md).
  Strictly `selene` and `stylua` compliant.
- **Skills:** Follow [`.agents/skills-styleguide.md`](.agents/skills-styleguide.md).
- **Tests:** Follow [`spec/AGENTS.md`](spec/AGENTS.md).

## 6. Specific Constraints

- **Do not** hardcode absolute paths unless necessary for system integrations.
  Use `${HOME}` or relative paths.
- **Do not** assume interactive input. Scripts should be capable of running
  non-interactively or via flags.
- **Do not** perform any `git commit` unless explicitly instructed by the user.
- **Lock Files:** Respect `package-lock.json` and other lock files.
