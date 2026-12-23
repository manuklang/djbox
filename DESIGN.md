# DJBOX – Design

The website takes its look from the app itself: dark surfaces like a club booth, the two deck colours as the only bright accents, numbers in monospace like a BPM display. The site is dark only, like the app.

The direction is derived from the existing app UI (`renderer/styles.css`, `native/Sources/DJBOXNative/Controls.swift`), not from a comparison of other websites.

## Color

| Token | Value | Role |
|---|---|---|
| `--bg` | `#0a0c11` | Page background |
| `--surface` | `#12151d` | Cards, panels, code blocks |
| `--surface-2` | `#171b25` | Hover on surfaces, table rows |
| `--line` | `#262c3a` | Borders, dividers |
| `--line-strong` | `#323a4c` | Borders of buttons and inputs |
| `--text` | `#e6e9f0` | Headings and body text (16.1:1 on bg) |
| `--text-2` | `#9aa4b8` | Secondary text (7.8:1) |
| `--text-3` | `#78839a` | Captions, labels (5.1:1 on bg, 4.8:1 on surface) |
| `--primary` | `#2ec5ff` | Deck A colour: primary buttons, links, focus ring (9.8:1) |
| `--primary-ink` | `#04131b` | Text on primary buttons |
| `--accent` | `#ff8a3d` | Deck B colour: secondary highlights, never for links |
| `--success` | `#3ddc84` | "Tested" ticks, sync locked |
| `--warning` | `#ffb02e` | Notices (e.g. "not notarised") |
| `--error` | `#ff3b5c` | Errors, REC |

The waveform colours (`#3d63ff`, `#ffb02e`, `#eaf6ff`) appear only inside screenshots and the hero waveform graphic.

## Typography

- **Text:** system stack `-apple-system, BlinkMacSystemFont, "SF Pro Text", Inter, "Segoe UI", system-ui, sans-serif`, weights 400 / 600 / 800.
- **Numbers, keys, code:** `ui-monospace, "SF Mono", Menlo, monospace`, weights 500 / 600.
- **Headings:** weight 800, letter-spacing -0.02em. Labels (eyebrows) are uppercase, 12px, weight 700, letter-spacing 0.14em.

| Step | Size / line height | Use |
|---|---|---|
| `--fs-xs` | 12 / 16 | Eyebrows, captions |
| `--fs-sm` | 14 / 20 | Meta, buttons |
| `--fs-base` | 17 / 28 | Body text |
| `--fs-lg` | 20 / 30 | Lead paragraphs |
| `--fs-xl` | 28 / 34 | H3 |
| `--fs-2xl` | clamp(32, 4.5vw, 44) / 1.1 | H2 |
| `--fs-3xl` | clamp(40, 7vw, 76) / 1.02 | H1 |

Body text lines stay within 68ch.

## Spacing

The base unit is 4px: 4, 8, 12, 16, 24, 32, 48, 64, 96, 128 (`--s-1` … `--s-10`).

- Content width is 1180px, with a side gutter of 20px on phones and 32px from tablet up.
- Sections are 96px apart (64px on phones).

## Shape and depth

- **Radius:** 6px for buttons and chips, 10px for cards, 14px for screenshots.
- **Shadows:**
  - one for screenshots only: `0 30px 80px -20px rgba(0,0,0,.7)` plus a 1px `--line` border;
  - none for anything else; depth comes from surface colour.

## Components

- **Primary button:** `--primary` fill with `--primary-ink` text.
  - Hover: 8% lighter.
  - Focus: 2px `--primary` ring with a 2px offset in `--bg`.
  - Disabled: 40% opacity.
- **Secondary button:** transparent with a `--line-strong` border and `--text` text. Hover uses `--surface-2`.
- **Quiet button / link:** `--primary` text, underlined on hover.
- **Card:** `--surface` with a 1px `--line` border, 10px radius and 24px padding. Cards never all look the same; feature rows alternate text and screenshot.
- **Chip:** 6px radius, `--surface-2`, mono 12px. Used for keyboard keys and BPM values.
- **Code block:** `--surface`, mono 14px, with a copy button.
- **Nav:** sticky, `--bg` at 85% with a bottom line. It holds the logo (two dots in the deck colours plus the "DJBOX" wordmark), anchors and a download button.
- **Footer:** `--line` top border, `--text-3` text, links to GitHub, the changelog and the licence.

## Imagery and icons

- **Screenshots:** real ones from the CI self-tests (`docs/*.png`, release `native-screenshot.png`) are the main imagery, never mock-ups.
- **Hero graphic:** an inline SVG waveform in the three band colours.
- **Icons:** inline SVG line icons, 1.5px stroke, 20px. No emoji as icons.
- **Gradients:** none, apart from the waveform. No glassmorphism, no gradient text.
