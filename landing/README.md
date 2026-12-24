# Flint Landing

Next.js 16 App Router project for the Flint marketing site, beta download flow,
release metadata, and optional licensing service.

## Development

From the repository root:

```sh
npm ci --prefix landing
npm run landing:dev
```

The production URL is configured with `NEXT_PUBLIC_SITE_URL`. Set it before deployment so canonical URLs, the sitemap, and robots metadata use the real domain.

Run `npm run landing:test`, `npm run landing:lint`, and
`npm run landing:build` before publishing. The production visual asset
requirements are in [ASSETS.md](./ASSETS.md).

## Public beta downloads

The home-page download form requires a first name, accepts an optional last name, verifies the submitted email with a six-digit one-time code, and stores the verified signup plus versioned terms acceptance in PostgreSQL. Only a successful verification returns the short-lived one-time handoff to the current versioned DMG. Apply migrations, configure Resend, verify the flow, and export signups with:

```sh
npm run landing:db:migrate
FLINT_BETA_TEST_EMAIL=you@gmail.com \
FLINT_BETA_TEST_URL=http://127.0.0.1:3000 npm run landing:beta:verify
npm run landing:beta:export > flint-beta-signups.csv
```

`FLINT_BETA_TEST_EMAIL` is used only by the disposable verifier, not by the
deployed website. It must be an inbox you control that supports plus-addressing;
the verifier derives a unique address for each run and deletes its test row.

After deploying, verify the public pages, security headers, and ARM64 release metadata with:

```sh
FLINT_PRODUCTION_URL=https://flint.moyezrabbani.dev npm run landing:production:verify
```

Current release metadata lives in `app/lib/beta/latest-release.ts` and is exposed to packaged Flint builds at `/api/releases/latest`.

### Landing palette

The homepage uses the paper and ink palette in `app/home.css`. Its orange waveform mark lives in `components/landing/brand-mark.tsx`. The shared Tailwind tokens for supporting pages still accept `NEXT_PUBLIC_FLINT_BASE_THEME` set to `warm` (default) or `slate`.

## Licensing API

The same Next.js deployment hosts Flint's server-side licensing endpoints. Copy
`.env.example` to `.env`, configure the server-only secrets, and run:

```sh
npm run landing:db:migrate
```

The complete endpoint contract, local-device protocol, and beta license
provisioning command are in [LICENSE_API.md](./LICENSE_API.md).

Deployment requirements for `flint.moyezrabbani.dev` are in
[DEPLOYMENT.md](./DEPLOYMENT.md).

### Homepage transfer measurements

Cold Chromium load of the local production server at 1440 × 900 with reduced motion,
in KiB rounded per category. To repeat, run `npm run build` and `npm start`
from `landing/`, use a fresh browser context, and sum Resource Timing
`transferSize` by file extension after network idle.

| Revision | JS | CSS | WOFF2 | WebP |
| --- | ---: | ---: | ---: | ---: |
| 5da6327 | 196 | 10 | 100 | 0 |
| 7827405 | 158 | 11 | 47 | 117 |
| Shared responsive landscape | 158 | 11 | 47 | 70 |

At 390 × 844 the responsive images transferred 20 KiB on a fresh load.
These measurements exclude HTML and other resources. They describe local
asset transfer, not production latency. Vercel Analytics requires a Vercel deployment.
