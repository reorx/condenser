# Condenser Frontend

React 19, Vite 6, strict TypeScript, Tailwind v4, shadcn/ui (new-york), TanStack Query v5,
React Router v7, pnpm. Read module comments before editing and
[frontend behavior](../kb/docs/frontend.md) before cross-component changes.

## Rules

- **Read and update the [module inventory](../kb/docs/frontend.md#module-inventory) in the same change**
  when adding, deleting, renaming, moving or repurposing a component, page, hook or lib module.
  One line per module, purpose first, rationale in the module docstring. Jump to
  [components](../kb/docs/frontend.md#components), [pages](../kb/docs/frontend.md#pages),
  [hooks](../kb/docs/frontend.md#hooks) or [lib](../kb/docs/frontend.md#lib).
- Render named components in `.map()`. Extract custom markup first, no inline anonymous components.
  Put reusable, loop-rendered or sizeable pieces in `components/`, under the feature subfolder
  when specific to one feature. Keep distinct siblings (sidebar rows, `Lightbox` and `XLightbox`)
  separate to avoid excessive props. Exclude generated `components/ui/` from the inventory,
  import as `@/components/ui/<name>`.
- **No copy in components.** Add a key to both `src/locales/zh/<namespace>.json` and `src/locales/en/` (Chinese first, named for its meaning,
  terms from the [glossary](../kb/docs/glossary.md)), then `t('namespace:key')` or `<Trans>`, both from
  `@/lib/i18n`, while rendering. Module-level tables store the key. Whole sentences with `{{name}}`,
  counts as `key_other` read through `t('key', { count })`. A wrong key fails `pnpm build`. Check with
  `pnpm i18n:lint` and, from root, `uv run scripts/i18n_check.py --surface web --langs zh,en`.
  Tests expect `t('…')`, not literals. English runs longer, so check both languages at 390px.
- Behavior changes usually need the [Swift counterpart](../kb/docs/ios.md) updated too.
  Check the twins named in the inventory.
- Read the [Telegram card tree](../kb/docs/timeline-message-box-components.md) before restructuring
  `MessageCard`. For shared envelopes follow [cache mutation rules](../kb/docs/frontend.md#cache-mutation-rules).
  Mirror backend JSON in `src/lib/types.ts` and check Kit models.

## Verifying UI changes

- For the **real app**, check `ps -o command -p $(lsof -ti :8792 -sTCP:LISTEN)` for `--reload` to avoid stale code.
  From root, `scripts/dev-browser-login.sh [session] [--backend URL] [--frontend URL] [--env FILE]`
  logs an `agent-browser` profile into `http://localhost:5792/...` past the unlock screen.
  [SearchView.test.tsx](src/pages/SearchView.test.tsx) covers search from URL to fetch and DOM.
- **Preview harness** at `/preview.html` runs in dev without backend or auth.
  `src/preview/main.tsx` provides theme, unread indicator and query client.
  `PreviewApp.tsx` adds the detail-pane provider, the gallery and a theme / unread / language toolbar
  (`?lang=en`).
  Add a case there for the state you are checking. `mocks.ts` has `makeMsg`, `makeItem`,
  `makeHnItem`, `makeXItem`, `makeRssItem`. Avatars 404 into initials there, as expected.
- To check **Vibe Reader without the extension**, use the harness bridge. Posting
  `{ns:'vibe-reader', v:1, type:'vibe-reader:hello', linked:true}` and then
  `vibe-reader:status` messages through `agent-browser eval` lights `VibeReaderBadge`.

```bash
agent-browser --session cond-preview open http://127.0.0.1:5792/preview.html
agent-browser --session cond-preview wait --text "<text on the page>"
agent-browser --session cond-preview screenshot /abs/path/shot.png --full   # --full needs an explicit path
agent-browser --session cond-preview find text "theme:" click               # toggle dark
agent-browser --session cond-preview close
```

Element-scoped screenshots are not supported. For a detail like an 8px dot, crop and
upscale the PNG with Pillow (`uv run --with pillow`).
