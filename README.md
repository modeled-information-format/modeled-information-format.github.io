# modeled-information-format.github.io

The organization Pages root for **MIF (Modeled Information Format)**. This repo
exists because an organization's root domain
(`https://modeled-information-format.github.io/`) can only be served by a repo
named `<org>.github.io` — the `.github` repo cannot serve the org root itself.

## What it publishes

One site, composed at deploy time from four sources:

| Path | Source | Built from |
| --- | --- | --- |
| `/` | Root landing | the [`.github`](https://github.com/modeled-information-format/.github) repo (`index.html`, `favicon.svg`) |
| `/specification/`, `/ns/`, `/schema/`, `/ontologies/`, and the spec's root files | MIF specification, namespace document, canonical and versioned JSON Schemas | the [`MIF`](https://github.com/modeled-information-format/MIF) repo (Astro/Starlight, `base: "/"`) |
| `/docs/` | Ecosystem documentation | the [`doc-site`](https://github.com/modeled-information-format/doc-site) repo (Astro/Starlight, `base: "/docs"`) |
| `/research-harness-template/` | Research-harness docs | the [`research-harness-template`](https://github.com/modeled-information-format/research-harness-template) repo (Astro/Starlight, `base: "/research-harness-template"`) |

The specification is composed at the **same paths** it has on its own site,
[`mif-spec.dev`](https://mif-spec.dev). The custom domain has **not** moved:
`mif-spec.dev` is still served by the `MIF` repo's own Pages deploy. This site
carries the spec at the same paths ahead of a domain move, so that every
`mif-spec.dev` address (schema `$id`s included) keeps resolving after it.

### What the spec contributes at the root

| Spec output | In the composed site |
| --- | --- |
| `specification/`, `ns/`, `schema/`, `ontologies/` | kept, same paths |
| `_astro/`, `pagefind/` | kept: the spec pages' assets and search index (`/docs/` has its own under `/docs/`) |
| `404.html` | kept: becomes the site's not-found page (the site had none) |
| `sitemap-index.xml`, `sitemap-0.xml` | kept: the spec's sitemap, naming `mif-spec.dev` addresses |
| `llms.txt`, `llms-small.txt`, `llms-full.txt` | kept: the spec's (`/docs/` has its own under `/docs/`) |
| `og-image.jpg`, `og-image-dark.jpg` | kept |
| `index.html` | **replaced** by the landing page |
| `favicon.svg` | **replaced** by the landing's (the two are the same file today) |
| `CNAME` | never copied: the custom domain is a Pages setting |

Known limits, left for the later steps:

- The spec's "Introduction" page is its `index.html`, so it is not in the
  composed site. The spec's sitemap, search index and sidebar still name `/`
  as that page; in the composed site `/` is the landing page.
- `/ontologies/` is also the address of the
  [`ontologies`](https://github.com/modeled-information-format/ontologies)
  repo's own project Pages site, and GitHub serves that whole path from the
  project site. The corpus files the spec build emits there
  (`/ontologies/index.json`, `/ontologies/*.ontology.jsonld`, ...) are in the
  composed site but are **not reachable** at this address while that project
  site exists. `scripts/assemble-site.sh` prints a warning for it on every
  build. This must be settled before the domain moves.

## How it deploys

[`.github/workflows/deploy.yml`](.github/workflows/deploy.yml) checks out the
four sources, builds the spec (as the `MIF` repo's own deploy does: vendor the
attested ontology corpus, `npm ci`, `npm run build`), builds the doc-site and
the research-harness docs, then calls two scripts:

- [`scripts/assemble-site.sh`](scripts/assemble-site.sh) copies the spec's
  `dist/` to `_site/` first, places the landing's `index.html` and
  `favicon.svg` over it, and mounts the other two under their paths. It fails,
  before writing anything, if two sources supply the same path, other than
  those two landing files.
- [`scripts/check-site.sh`](scripts/check-site.sh) fails the deploy if
  `_site/` is missing `schema/mif.schema.json`, `schema/index.json`, any
  version or alias folder named in that catalog (`latest/`, `v1/`, ...), any
  file the catalog names, the namespace documents under `ns/`,
  `specification/overview/`, or if `/index.html` is not the landing page. It
  also compares every file of the spec build with `_site/`.

To reproduce the composition locally, build each source and run the same two
scripts:

```bash
scripts/assemble-site.sh --spec <MIF>/dist --landing <.github> \
  --docs <doc-site>/dist --research-harness <research-harness-template>/dist --out _site
scripts/check-site.sh --site _site --spec <MIF>/dist --landing <.github> --research-harness
```

All actions are SHA-pinned per the org Actions policy.

### What triggers a rebuild

| Source | Trigger |
| --- | --- |
| this repo | push to `main`, or a manual run (`workflow_dispatch`) |
| `research-harness-template` | `repository_dispatch` of type `source-updated`, sent on merge |
| `MIF` | `repository_dispatch` of type `mif-spec-updated` (accepted here; the sending job in `MIF` is not added yet) |
| `.github`, `doc-site` | none, by decision: run the workflow by hand after a merge |

### Credentials

Cross-repo source checkouts are authenticated via the org `pages` GitHub App,
one of the six least-privilege apps (ADR-011), using
`actions/create-github-app-token`, never the default `GITHUB_TOKEN`:

- `vars.PAGES_CLIENT_APP_ID`: the GitHub App client ID
- `secrets.PAGES_CLIENT_APP_PRIVATE_KEY`: the app's private key

The token is scoped to `.github`, `MIF`, `doc-site` and
`research-harness-template`, and is used only to read them. The spec's
ontology-vendoring step uses the read-only `ci` app
(`vars.CI_CLIENT_APP_ID`, `secrets.CI_CLIENT_APP_PRIVATE_KEY`), scoped to
`ontologies`, as the `MIF` repo's own deploy does. This repo is checked out
with the default token, and the Pages deployment step uses the run's ephemeral
OIDC token.

## Release process

This repository follows the shared, audit-gated attested release process of the
[`modeled-information-format`](https://github.com/modeled-information-format)
organization. The governing process — punch-list audit, epics and sub-issues, a
decision log, a release workplan issue, one PR per epic under GitHub Flow, and
the attested cutover — is documented in the org
[release runbook](https://github.com/modeled-information-format/.github/blob/main/docs/runbooks/release-runbook.md).
