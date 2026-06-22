# Kodiak

Kodiak turns `#blog`-tagged [Bear](https://bear.app) notes into a navigable static HTML site. Every note becomes a post page, an index page is generated automatically, image attachments are copied alongside their post, and an optional `--watch` mode keeps the site in sync as you write.

Kodiak ships three surfaces:

- **`kodiak`** — the command-line driver.
- **`Kodiak.app`** — a native macOS menu-bar app that wraps the watch loop and guides first-run Cloudflare setup. The blog regenerates automatically as you edit notes in Bear.
- **`Kodiak`** — the reusable Swift library that all the surfaces share (`BearStore → PostIndex → Renderer → SiteBuilder → Publisher`).

## Prerequisites

- **[Bear](https://bear.app)** installed at `/Applications/Bear.app`. Kodiak shells out to the bundled `bearcli` (custom paths can be supplied programmatically via `BearCLIStore(executableURL:)`).
- **macOS 13+** for the library / CLI.
- **macOS 15+** for the menu-bar app (`Kodiak`).
- **Swift 5.10+** (Xcode 15.3 or newer ships a compatible toolchain for the library / CLI; use Xcode 16 or newer to build `Kodiak.app`).

## Download

Download the latest `Kodiak` zip from GitHub Releases, unzip it, and move `Kodiak.app` to `/Applications`.

Kodiak is distributed outside the Mac App Store. macOS may ask you to confirm that you want to open an app downloaded from the internet on first launch.

## Build from source

```bash
git clone https://github.com/rennarda/Kodiak.git
cd Kodiak
swift build -c release
sudo cp .build/release/kodiak /usr/local/bin/kodiak
```

Now `kodiak` is on your `$PATH` from any directory.

## Configuration lives in Bear

Kodiak reads its configuration from a single Bear note tagged **`#blog/configuration`**. The note contains a TOML document — either inside a fenced code block (recommended for syntax highlighting in Bear) or as the raw body. Multiple matching notes is undefined behaviour; make the tag unique.

The configuration note is **automatically excluded** from the rendered site.

### Create the note

In Bear, create a new note. The body can look like either of these:

**With a fenced code block (recommended):**

````markdown
# Blog Configuration

```toml
site_title = "Example Notes"
author = "Alex Example"
base_url = "https://notes.example.com"
output_directory = "./site"
```

#blog/configuration
````

**Raw TOML in the body** (Bear's leading `#` heading and tag lines are valid TOML comments, so they're ignored by the parser):

```markdown
# Blog Configuration

site_title = "Example Notes"
author = "Alex Example"
base_url = "https://notes.example.com"
output_directory = "./site"

#blog/configuration
```

### Configuration keys

| Key                | Required | Default               | Notes                                                                  |
|--------------------|----------|-----------------------|------------------------------------------------------------------------|
| `site_title`       | yes      | —                     | Used in `<title>` and the header link.                                 |
| `author`           | no       | `""`                  | Reserved for future templates.                                         |
| `base_url`         | no       | `http://localhost/`   | Used by future absolute-URL features.                                  |
| `output_directory` | no       | `site`                | Relative paths resolve to the current working directory.               |
| `source_tag`       | no       | `blog`                | Notes tagged `#<source_tag>` (and descendants) are read.               |
| `draft_tag`        | no       | `blog/draft`          | Notes with this tag stay out of the public output.                     |
| `config_tag`       | no       | `blog/configuration`  | Lets you change which tag identifies the configuration note.          |
| `feed_max_entries` | no       | `10`                  | Maximum number of entries in the Atom feed.                            |
| `feed_excerpt_paragraphs` | no | `2`                  | Number of paragraphs of each post's body to include in a feed entry. A "Continue reading →" link is appended when truncation happens. |

### Site image

To set the browser tab icon and the image advertised in the Atom feed, attach
an image to the `#blog/configuration` note under a `# Site image` heading:

```markdown
# Site image
![](avatar.png)
```

Kodiak copies the referenced attachment to `icon.png` at the site root,
adds favicon metadata to generated HTML pages, and emits Atom `<icon>` and
`<logo>` elements that point at `base_url + "icon.png"`. Set `base_url` to the
published site URL so feed readers see the public image URL.

### Homepage intro

The `# pinned` section in the configuration note appears above the post list
on the homepage. With the default Bear theme it can act as a compact homepage
intro:

```markdown
# pinned

## Kodiak
Publish Bear notes as a static site.

![Kodiak screenshot](kodiak-home.png)

- [[About]]
- [[Projects]]
- [[Now]]
```

The first `h2` heading and paragraph become the homepage headline and supporting
line. The first image is displayed as a prominent visual, and links in the
section are styled as navigation cards when they appear in a pinned list. The
post list below the pinned section still includes Kodiak's generated homepage
excerpts.

### Local override (optional)

For development, CI, or one-off testing you can bypass Bear entirely with a TOML file on disk:

```bash
kodiak build --config ./kodiak.toml
```

When `--config` is supplied the Bear lookup is skipped.

## Kodiak menu-bar app

Kodiak is the friendly macOS menu-bar app for `kodiak build --watch`. It runs the watch loop continuously, writes the generated site to your chosen output folder, and can publish to Cloudflare Pages via your installed `wrangler` CLI.

**Open** `KodiakApp.xcworkspace` in Xcode and run the shared **KodiakApp** scheme, which builds `Kodiak.app`. The first launch shows a "Setup required" state in the menu — open **Settings…** and pick the folder where your generated site should live (it'll be remembered across launches via a security-scoped bookmark).

### First-run setup

On first launch, Kodiak opens a setup checklist. The app checks whether Bear is installed, whether an output folder is selected, whether the `#blog/configuration` note can be loaded, whether `wrangler` is installed, whether Cloudflare login works, and whether a Pages project name is configured.

Kodiak does not install tools or run setup commands for you. It shows the exact Terminal commands and a copy button for each one:

```bash
brew install cloudflare-wrangler
wrangler login
wrangler pages project create <project-name> --production-branch main
```

After running a command in Terminal, return to Kodiak and click **Refresh** in the setup window.

The menu, once configured, contains:

- A live status line: *Watching · N posts · last build HH:MM*, or *Build failed — …* with the most recent error.
- **Rebuild now** — force a full re-render against the current configuration. Useful after editing a page or the configuration note (the watch loop doesn't pick up either live).
- **Publish** — deploy the output folder to Cloudflare Pages via `wrangler`. Greyed out until you set the Cloudflare project name in Settings. See [Publishing to Cloudflare Pages](#publishing-to-cloudflare-pages).
- **Reveal output folder** — open the build directory in Finder.
- **Open site** — open `index.html` from disk.
- **Open published site** — appears once you've successfully published; opens the live `https://<project>.pages.dev` URL.
- **Paused** — sticky toggle. While paused, the watch loop is idle and the menu-bar icon turns gray.
- **Errors (N)** — submenu listing up to the last 20 failures. Click any entry to copy its full text to the clipboard.
- **Settings…** and **Quit Kodiak**.

Errors trigger a single macOS notification when a build starts failing (and another when it recovers). Success notifications are deliberately quiet — the menu's status line covers them.

The app is intentionally **not** sandboxed: shelling out to `bearcli` (which itself reads Bear's group container) doesn't survive App-Sandbox restrictions; the same is true of the `wrangler` process. All blog configuration (site title, base URL, source tag, draft tag, feed limits, header / pinned / footer sections) still comes from the same `#blog/configuration` note in Bear that the CLI reads. The Settings sheet only carries app-side preferences: output folder, Cloudflare project name, and the auto-publish flag.

## Publishing to Cloudflare Pages

Kodiak can deploy the output folder to [Cloudflare Pages](https://pages.cloudflare.com) — Cloudflare's free static-site hosting — via Cloudflare's `wrangler` CLI. Pages gives you a global CDN, free HTTPS, free custom domains, and 500 deploys/month on the free tier, which is comfortable headroom for normal blogging.

### One-time setup

1. **Install `wrangler`** (it's npm under the hood; Homebrew packages it):

   ```bash
   brew install cloudflare-wrangler
   ```

2. **Log in**:

   ```bash
   wrangler login
   ```

   Opens a browser, signs you into Cloudflare (creating an account if needed), and stores credentials in `~/.config/.wrangler/`. No per-deploy auth after this.

3. **Create the Pages project** — pick a name; it becomes `https://<name>.pages.dev`:

   ```bash
   wrangler pages project create <name> --production-branch main
   ```

4. **Tell Kodiak the project name.** Open the menu-bar app's **Settings…** sheet and enter your `<name>` in the **Cloudflare Pages project** field. The **Publish** menu item lights up immediately.

### Publishing

- **Manual:** click **Publish** in the menu. The status flips to *Publishing…* and lands a `https://<hash>.<name>.pages.dev` preview URL plus the canonical `<name>.pages.dev` within ~10 seconds.
- **Automatic:** tick **Auto-publish after each rebuild** in Settings. Every successful build that produced artifacts (initial build at launch, every watch-loop tick that picked up a Bear edit, every manual Rebuild) fires a deploy in the background. Bursty edits coalesce: at most one deploy runs at a time, with one queued behind it, so a flurry of saves never queues N independent deploys.

### Custom domain

In the Cloudflare dashboard: **Pages** → your project → **Custom domains** → **Set up a custom domain**. Cloudflare prints the DNS records you need (usually a `CNAME` to `<name>.pages.dev`); add them at your registrar. HTTPS is free and automatic.

### Implementation notes (for the curious)

- Wrangler is invoked via `/bin/zsh -lc` so the user's `PATH` and the `wrangler` auth are picked up exactly as they would be from Terminal.
- `Process.currentDirectoryURL` is pointed at a per-app folder under `~/Library/Caches/<bundle-id>/wrangler` because wrangler writes deploy metadata to `.wrangler/cache` in its CWD; a launchd-spawned app inherits `cwd=/` and cannot write there.
- Failures (no wrangler on PATH, not logged in, project not yet created) appear in the Errors submenu with the full wrangler output. Setup guidance is available from **Setup...**. They **don't** flip the watch-loop status to "Build failed" — publish is a side-channel concern, not a build concern.

## CLI usage

### Build the site once

```bash
kodiak build
```

Renders every published `#blog`-tagged note to HTML, copies attachments, and writes the site to `output_directory`.

### List what would be built

```bash
kodiak list
```

Prints a table of every `#blog`-tagged note with its slug, date, draft status, and title. Useful for sanity-checking what Bear is feeding to the pipeline.

### Watch mode

```bash
kodiak build --watch
```

After the initial full build, Kodiak polls Bear on a configurable interval (default 60 s). When a `#blog`-tagged note changes, only that post is re-rendered and the site index is regenerated. Ctrl-C to stop.

```bash
kodiak build --watch --poll-interval 30   # poll every 30 s
```

### Useful flags

All flags are available on `build` unless noted:

| Flag                          | Description                                                                                  |
|-------------------------------|----------------------------------------------------------------------------------------------|
| `--config <path>`             | Read the TOML from a local file instead of Bear.                                             |
| `--config-tag <tag>`          | Look for the configuration note under a different sub-tag.                                   |
| `--source-tag <tag>`          | Override the source tag for one run (e.g. `--source-tag essays`).                            |
| `--output <dir>`              | Override `output_directory` for one run.                                                     |
| `--include-drafts`            | Render `#blog/draft` notes too. (Useful for local previewing.)                               |
| `--watch`                     | Stay running and incrementally republish on change. (`build` only.)                          |
| `--poll-interval <seconds>`   | Watch-mode polling interval. (`build` only.)                                                 |
| `--verbose`                   | Log post and artifact counts (and per-tick output in watch mode).                            |

### Exit codes

- `0` — success.
- `1` — build error (slug collision, render failure, publish failure, etc.).
- `2` — configuration error (note not found, malformed TOML, missing `site_title`).
- `64` — usage error (handled by ArgumentParser).

## Supported Bear markup

Kodiak renders the full set of Bear styling Bear's own Markdown export emits:

- **Headings, lists, blockquotes, links, images, code blocks** — standard CommonMark, parsed via [swift-markdown](https://github.com/apple/swift-markdown).
- **Tags** — `#blog` (the source tag) is stripped from the output. Every other tag becomes `<span class="tag">#name</span>` so you can style it via CSS. Continuation segments may contain digits (so `#work/log/2026/05/06` is one tag).
- **Wiki links** — `[[Other Note]]` resolves to another `#blog` post when its title matches; unresolved links render as `<span class="wiki-unresolved">`.
- **Highlights** — Bear's `==highlight==` (with optional 🟢🔴🔵🟡🟣 colour prefix) becomes `<mark class="hl-<colour>">`.
- **Underline** — `~underline~` becomes `<u>`.
- **Strikethrough** — `~~struck~~` becomes `<del>`.
- **Inline math** — `$expr$` becomes `<span class="math">expr</span>`. Doesn't fire on prose like `$5 and $10`.
- **Footnotes** — `[^id]` references plus `[^id]: definition` at the bottom render as a `<section class="footnotes">` with back-references.
- **GitHub-style alerts** — `> [!NOTE|TIP|IMPORTANT|WARNING|CAUTION]` blockquotes become themed `<aside class="alert alert-<type>">` blocks, with an optional title after the marker.
- **TOML frontmatter (`+++…+++`)** at the top of a note overrides Bear's title/date/slug/tags/draft on a per-post basis.
- **JSON metadata comments** (Bear's `<!-- {"preview":"true"} -->` link previews) are stripped automatically.

## Product-style pages

Notes tagged `#blog/page` are still ordinary Markdown pages, but the default
Bear theme gives them a stronger standalone layout when you structure them
with headings, short intro copy, and images:

```markdown
# Kodiak
Publish a Bear notebook as a quiet, durable static site.

![Kodiak menu bar app](kodiak-hero.png)

## Write in Bear, publish to the web
Compose where your notes already live, then generate static HTML.

### Native workflow
Kodiak reads Bear notes directly and keeps the output in sync.

### Static output
Every post, page, image, tag index, and feed entry becomes plain files.
```

The first paragraph after the page title is styled as a subtitle. The first
direct image paragraph is styled as a prominent visual for the page. `##`
headings open major sections, while `###` headings work well for feature-level
points.

For homepage-style pinned navigation on the index page, use a Markdown list so
the Bear theme can promote links in that pinned list into cards without
affecting ordinary inline prose links:

```markdown
- [[About]]
- [[Projects]]
- [[Contact]]
```

## Output layout

```
site/
├── index.html
├── style.css
└── posts/
    └── <slug>/
        ├── index.html
        └── assets/
            └── <attachment-files>
```

Each post is self-contained under `posts/<slug>/`. The stylesheet is a single hand-written file; tweak it by editing `Sources/Kodiak/SiteBuilder/Templates.swift`.

## Limitations (today)

- A note edited **during** the initial build of `--watch` may be skipped on the first poll. Restart fixes it.
- The configuration note itself can't be edited live: `--watch` doesn't reload it mid-session. Restart (or click **Rebuild now** in the app) to pick up config changes.
- **`#blog/page` content edits aren't live-tracked.** A page edit in Bear needs a manual **Rebuild now** (or app restart) to re-render the page itself. The page is still carried through every watch tick for slug-map resolution, so wiki-links to it never break — only the page's own body lags.

## Public distribution notes

Kodiak is intended for technical users who are comfortable downloading a GitHub Release and running a Developer ID signed macOS app outside the Mac App Store. The app does not install Bear, Homebrew, Wrangler, or Cloudflare credentials for you; the first-run setup window shows the exact Terminal commands to run and provides copy buttons.

Kodiak is intentionally not sandboxed. It launches Bear's bundled `bearcli` to read notes and launches the user's installed `wrangler` command to publish to Cloudflare Pages. It stores app preferences locally using macOS user defaults and security-scoped bookmarks. Kodiak does not include analytics or telemetry.

## Tests

```bash
swift test
```

Integration tests that shell out to the real `bearcli` are gated on `KODIAK_INTEGRATION`:

```bash
KODIAK_INTEGRATION=1 swift test --filter KodiakIntegrationTests
```

## License

Kodiak is released under the MIT License. See [LICENSE](LICENSE).
