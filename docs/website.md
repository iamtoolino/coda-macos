# Website

The website is `docs/index.html` with `site.css`, `site.mjs`, `scenes.mjs` and `assets/`. It is a dependency-free static site: no build step, analytics, server connection, audio, or external fonts. Vercel serves the `docs` directory as the project root with no build command, so every file in `docs` is publicly reachable on the site.

From the repository root:

```sh
python3 scripts/preview-homepage.py
node scripts/check-homepage.mjs
```

Open `http://127.0.0.1:4173/` for the local preview.

Each visit chooses and begins loading a random artwork theme before the page body is parsed, so those matching screenshots are the first visible scene rather than a brief Sigh placeholder. Now Playing, Home, Album, and the page tint then cycle together automatically: the first change starts after 3.5 seconds, then each scene holds for 6.5 seconds with an 850 ms crossfade. Reduced motion keeps automatic playback but swaps images instantly. Both pause controls operate the same slideshow. It pauses in hidden tabs or when all screenshots are offscreen.

The twelve captures show four artwork themes in Now Playing, Home and Album. They are served as WebP (quality 86, alpha kept). CSS hides exterior black padding. They demonstrate appearance, not exact in-app transitions or a playable web client. Installation details remain in the main repository README; the homepage links to them under the download button and in the footer, without a notarization label. `assets/og-image.jpg` is the link-preview image; `og:url` and `og:image` use the absolute https://coda-macos.vercel.app/ address because link previews require it.

Static checks validate assets and syntax, not visual quality. Human verification should cover desktop, narrow laptop and phone widths; random initial themes; all three synchronized screenshots; pause/resume; and reduced-motion settings.
