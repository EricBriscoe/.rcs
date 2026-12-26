# .rcs

Shell, editor, Rex, and Claude Code configuration for macOS. Setup requires Apple Silicon Homebrew (`/opt/homebrew`).

## Install / sync

```sh
git clone https://github.com/EricBriscoe/.rcs.git ~/dev/.rcs
cd ~/dev/.rcs
./setup.sh   # backs up conflicting resources
```

Setup installs shell/editor tools, Starship for Zsh, and the locked LazyVim plugins. Reruns preserve correct links and back up conflicts to `~/.local/state/rcs/backups`. `:Lazy sync` updates plugins.

If `claude` is on PATH, setup links root `AGENTS.md` to `CLAUDE.md` and each skill in `skills/` into `~/.claude`, and into `CLAUDE_CONFIG_DIR` when set. It never edits `AGENTS.md`; credentials and other Claude files stay unchanged. Editor links respect `XDG_CONFIG_HOME`.

## Skills

- [`/schlep`](skills/schlep/SKILL.md): stage all non-ignored changes, commit, and push to the upstream.
- [`/rex-orchestrator`](skills/rex-orchestrator/SKILL.md): one tab that tracks, briefs and relays for all the others. Works with [tab tidy](rex/tab-tidy/README.md). A [panel](skills/rex-orchestrator/panel) opens beside the orchestrator's chat with every open ask; `/asks` reopens it.

## Checks

```sh
bash -n setup.sh setup-common.sh
python3 -m unittest discover -s tests -v
git diff --check
```

## Machine-local config

`~/.zshrc.local` loads last for private paths, secrets, and shell functions. Optional, gitignored `nvim/lua/plugins/local.lua` supplies lazy.nvim specs; return `{}` if none.

## Shell and other files

[zshrc](zshrc) uses [Starship](https://starship.rs) for its prompt, optional tool integrations, daily compinit caching, and branch tab titles. `./setup.sh` installs Starship through Homebrew (safe to rerun); shell startup only initializes it if installed. It selects Homebrew Python for virtualenvwrapper. Directory changes activate `<git-root>/venv` or `~/.venvs/<main-repo-name>` across worktrees; only these environments are deactivated automatically.

- `cleandocker`: confirm, then remove all containers and prune Docker data.

[tmux.conf](tmux.conf) uses pane titles.

## Neovim

[nvim/](nvim/) uses LazyVim. `lazyvim.json` selects extras; `lazy-lock.json` pins plugins. Extras cover Python, TypeScript/Biome/ESLint, SQL, Terraform, Docker, YAML/JSON/TOML, Markdown, Git, Rust, Prettier, and neotest. Prettier requires project config.

`lua/util/project.lua` resolves per-project venvs. Git roots take priority over LSP roots. Python uses `<root>/venv`, `<root>/.venv`, then `$WORKON_HOME/<main-repo-name>` (default `~/.venvs`). Without a root it can use `$VIRTUAL_ENV`. The selected venv supplies Python and Ruff when available.

`lua/plugins/python.lua` wires basedpyright, ruff, and neotest to the project venv. Format on save uses project tools. Indentation is four spaces, two for Lua. `.tf`/`.tofu` use Terraform; Compose uses its language server.

Leader: Space; `<space>sk` lists mappings.

| Keys | Action |
|---|---|
| `<space>tt` / `<space>tr` / `<space>ts` | Test file / nearest / summary |
| `<space>cv` / `<space>gg` | Venv picker / lazygit |
| `<space>uf` / `<space>uF` | Toggle format globally / for buffer |

Outside Mason, install Neovim, ripgrep, fd, fzf, lazygit, tree-sitter-cli, rust-analyzer, a C compiler, and a terminal Nerd Font.
