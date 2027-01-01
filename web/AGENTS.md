# Workbench frontend

Run from `web/`. Use Bun 1.4 and a Vite-compatible Node installation (tested on Node 24.10). `bun install --frozen-lockfile` restores dependencies. `bun run dev` starts Vite at http://127.0.0.1:5173 and forwards /api to http://127.0.0.1:18746. Set PIANO_API to override the backend URL. Keep audio, checkpoints, and experiment output outside the Vite root and use same-origin requests.

- Read `.agents/skills/heroui-examples/SKILL.md` before substantial UI work.
- Use `src/app` for composition and providers, `src/components/<feature>` for specialized views, `src/components/ui` for reusable compositions, and `src/lib` for pure helpers. Prefer named exports and the `@/` alias. Colocate Bun tests as `*.test.ts`.
- `bun run check` checks Biome lint, formatting and import order. `bun run fix` applies safe changes, `bun run format` formats only. Run `bun test && bun run build` for unit tests, strict TS and production bundling. Use `bun run typecheck` for TS alone.
- For browser changes use an isolated session with the Vite server running. Refresh snapshot refs after each interaction. Use generated fixtures and keep screenshots out of version control.

```sh
export AGENT_BROWSER_SESSION="$(agent-browser session id --scope worktree --prefix piano)"
agent-browser open http://127.0.0.1:5173
agent-browser snapshot -i
agent-browser errors
agent-browser screenshot /tmp/afterkey-workbench.png
agent-browser close
```

## Reference audit

The reference web app and its parent use Bun's build API and server. This workbench keeps Bun for dependency management, scripts and tests, with Vite and @tailwindcss/vite per request. It follows the reference's React 19, TanStack Query, HeroUI 3.2.9, React Icons, strict TypeScript, Biome and CSS import order. The reference theme included manual blend overrides for Bun's CSS bundler. Vite uses the library's derived colors directly.

The parent registered an optional HeroUI React MCP server via bunx. Its web subproject included a custom docs CLI and a Claude examples skill pointing to absent example pages. The local adaptation reads installed declarations directly, so versioned APIs are available offline without MCP, downloaded examples, or copied docs.

## Playback regression

With a synthetic reference selected, choose **Loop 5s** and press Space. Use 1 for Original audio, 2 for Kasper MIDI and 3 for Transkun MIDI. Verify that X and **Switch** alternate between the original and the most recently selected MIDI track. A single available render should work too. Choose Grand piano, Electric piano or Synth pluck under MIDI sound. Both models use the same sound. The previous instrument should keep playing while a new one renders locally.

Check that the selected button (`.listen [aria-pressed=true]`) and `.time` follow the switch without resetting. Exercise X twice after 3 and again after 2 during playback. Verify a loop wrap and check the console. Handle these shortcuts once in the capture listener. Adding equivalent HeroUI shortcut handlers can cause duplicate keyboard actions.
