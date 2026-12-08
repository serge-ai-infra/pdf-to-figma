# Usage

The reference for every stage. Start with the
[Quick start](../README.md#quick-start-one-pdf-one-command) in the README;
requirements and install are there too.

## Extracting

```
.venv/bin/pdf2figma extract report.pdf -o report.ir.json --pretty
```

Writes geometry, style and text as JSON — text runs with font, size and exact
fill color; shapes as rect, ellipse, line or path; images. No interpretation: a
donut is an ellipse and some curves, and naming it is a later stage's job.

Coordinates are top-left with y downward, in PDF points. The output records no
path and no filename, so an extract can be shared without disclosing its source.

`--pages 2-4,7` limits the work; `--no-text-color` is faster and blinder.

## Building an inventory

Once you have IR for one or more documents built from the same template:

```
.venv/bin/pdf2figma inventory report-*.ir.json -o report.inventory.json --pretty
```

Reports a color palette, a type scale, a spacing grid, and recurring shape and
text atoms — each with how often it occurs, how many of the input documents it
appears in, and how much unifying it cost. A single file works; more documents
of the same template make the report stronger, since only a corpus can say
which differences are the template and which are the data.

Every clustering tolerance is a flag (`--color-tolerance`, `--size-tolerance`,
`--spacing-tolerance`, `--min-occurrences`) and is echoed back in the report —
never a hidden default you have to remember.

## Emitting a payload

Once you have IR for the document you want to build and an Inventory from its
corpus:

```
cd emitter && npm install && npm run build
node dist/src/cli.js ../report.ir.json ../report.inventory.json \
  --profile ../report.profile.json -o ../report.payload.json --pretty
```

Matches every node against the Inventory's tokens and candidates, and turns
the result — plus an optional profile deciding which candidates become
components, with what name, with live text or not — into a payload the Figma
plugin can build from. `--profile` is optional; without one, nothing gets
componentized and every node lands as a plain shape or text node.

`--page N` selects a page (1-based, default 1) — one payload, one page, same
granularity as vector import. The pt→px (×4/3)
conversion happens here, once; nothing upstream or downstream touches it.

## Building in Figma

```
cd figma-plugin && npm install && npm run build
```

Then in Figma Desktop, **Plugins → Development → Import plugin from
manifest…**, pick `figma-plugin/manifest.json`. The plugin's third panel picks
a `*.payload.json` and builds it: components + instances for every candidate
the profile asked to componentize, plain nodes for everything else. Re-running
against the same file updates existing component masters instead of
duplicating them — see [figma-plugin/README.md](../figma-plugin/README.md) for
what that does and doesn't cover this pass (no auto layout, no variables, no
variants yet).

## Geometry donors

`path`-kind shapes (donuts, gauges, custom curves) carry only a bbox — the
extractor never keeps a raw contour — so `emit` marks every one
`unsupported` and stops there. This is the tool that gives them geometry
back, inherited from the PDF's own vector conversion rather than generated:

```
.venv/bin/pdf2figma convert donor report.pdf report.ir.json -o donors.json --pretty
```

Converts the page to SVG once, then crops it down to each region: keeps
only the geometry that falls inside that region's bbox, drops every text
glyph unconditionally (the build step already creates live text for the same region
from the IR — outlining it too would draw a dead copy underneath), and
rewrites the result to a small standalone SVG sized to just that bbox.

No `--ids` needed for the normal case — every `path`-kind node on the page
gets a donor. On a real report that's routinely over a hundred (rounded
bars, donuts and curved section headers are all curves to a PDF, all
`path` to the extractor's classifier — on one real page `path` outnumbered `rect`
ten to one), so hand-picking which ones matter doesn't scale.
`--ids p0.c12,p0.c15` still works for a scoped/ad-hoc run against one
region.

`pdftocairo -svg`'s own `-x/-y/-W/-H` crop flags do **not** work for this —
verified directly: they silently leave vector output at full page size and
only affect raster formats. `convert donor` crops by filtering the SVG's
own elements instead. See
[docs/specs/s3.5-geometry-donor/spec.md](specs/s3.5-geometry-donor/spec.md)
for the mechanism.

In Figma Desktop, the plugin's fifth panel imports the result: one
`createNodeFromSvg` per donor, positioned and tagged the same way every
other built node is — so `verify structural` picks it up with zero changes
to the payload or verify models. **Run order matters**: import donors
*after* Build (panel 3 clears the frame on every run) and *before* Export
built IR (panel 4) if the donor should show up in the structural diff.

## Verifying a build

Once you've built something (previous section), export what actually got
built from the plugin's fourth panel — a `*.built.json`, the counterpart to
the payload in the other direction — then compare it back against the source:

```
.venv/bin/pdf2figma verify structural report.ir.json build.built.json \
  --payload report.payload.json -o report.structural.json --pretty
```

Reports, per source node: `matched`, `mismatched` (with the actual
difference — "fill '#336699', expected '#3366cc'"), `missing` (nothing built
for it — could be an intentional build-time skip or a real bug, this tool doesn't
judge which), or `extra` (built but untraceable to any source node).
`--payload` is optional and attaches the emitter's own recorded reason to a
`missing` region when there is one.

For the visual half, render a reference PNG and export the same page from
Figma at the same DPI (see "Measuring the ceiling" below for exactly how),
then:

```
.venv/bin/pdf2figma verify perceptual reference.png exported.png report.ir.json \
  --dpi 200 -o report.perceptual.json --pretty
```

Crops both images to every source node's own bbox and compares per region —
never the whole page, since a broken region can hide inside a page-level
average. A whole-image number is still reported too, for continuity with the
ceiling measurement, but the per-region results are the point.

Neither command fixes anything — see
[docs/specs/s5-verify/spec.md](specs/s5-verify/spec.md) for what's
deliberately out of scope this pass (the repair loop, chiefly).

## Repair triage

Two verification reports in, a triage in — still nothing gets fixed
automatically. `structural` groups a report's mismatches by what actually
diverges and says whether that pattern is worth fixing in the pipeline itself:

```
.venv/bin/pdf2figma repair structural report.structural.json \
  -o triage.json --pretty
```

A pattern recurring in `--systemic-threshold` (default 2) or more regions is
`systemic`; below that, `one-off`. Feed it several reports at once — from
different documents built the same way — to triage across a corpus, not just
one page.

For perceptual mismatches, `perceptual-round` tracks a region's score across
repeated runs and marks it `needs-human` once it's gone `--needs-human-after`
(default 2) rounds without improving — the bookkeeping a human-applied
fix-and-remeasure cycle needs:

```
.venv/bin/pdf2figma repair perceptual-round report.perceptual.json \
  --previous previous-round.json --threshold 95 -o round.json --pretty
```

Before that cycle's first fix attempt, `crops` saves the reference, candidate
and diff-map images a hypothesis needs — the same three inputs
`docs/architecture.md` describes for a vision-assisted repair step:

```
.venv/bin/pdf2figma repair crops reference.png exported.png report.ir.json \
  --ids p0.t5,p0.r12 --dpi 200 -o work/repair-crops/
```

Writing the hypothesis itself — what's actually wrong, looking at those three
images — isn't something this command does; ask an agent (or look yourself)
and feed the result back in via `perceptual-round --hypotheses`. See
[docs/specs/s6-repair-triage/spec.md](specs/s6-repair-triage/spec.md) for
why that step stays manual.

## Regression checks

Every deterministic-code check this repo can run without opening Figma, in
one command:

```
./scripts/verify-regression.sh
```

Python tests + `ruff` + `mypy --strict`, the emitter's own test suite +
`tsc`, and the plugin's `tsc --noEmit` — including a set of synthetic
fixtures shaped after three real bugs this project already shipped and
fixed (font-suffix stripping, component-instance recolor, and the
`pdftocairo` vector-crop flags that turn out not to work at all — see
[docs/specs/regression-harness/spec.md](specs/regression-harness/spec.md)).
Building, importing donors and exporting built IR in Figma Desktop stay
manual either way — nothing here can automate the one step that genuinely
needs a live plugin session.

## Probing a document

Before anything else, find out what a given PDF is actually made of:

```
./scripts/probe-pdf.sh <input.pdf> work/probe
```

Writes a report plus per-page SVG and PNG renders under the output directory.
Nothing leaves your machine.

## Measuring the ceiling

Two different rendering engines are involved, so a perfect score is not
reachable. Before judging any rebuild, find out what *is*: import the vector
conversion into Figma untouched, export it back, and compare against the
reference render.

```
./scripts/probe-pdf.sh report.pdf work/probe 200   # reference + vector
# import work/probe/svg/page-1.svg via the plugin, export at 200 dpi
python scripts/compare-images.py work/probe/png/page-1.png exported.png -o diff.png
```

That number is the ceiling. Later stages are scored against it, not against 100%.
See [figma-plugin/README.md](../figma-plugin/README.md).
