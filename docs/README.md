# Kredo Documentation

Start with the [three-minute demo](DEMO.md) or the [screenshot gallery](screenshots/README.md).
The first prototype took about 8.6 hours. The [project history](../README.md#the-experiment)
covers about 25 hours of active work through the December 25, 2026 merge.

## Project documents

| | Directory | What it is |
|---|---|---|
| 1 | [**`prd/`**](prd/) | **Planned.** 18 documents specifying the product before any code existed — vision, subsystems, data model, API contracts, actor specs, roadmap. Preserved unedited; historical, not current. |
| 2 | [**`fractalflow/`**](fractalflow/) | **Modelled.** The public design contracts describe the earlier prototype. See the implementation log for later changes. |
| 3 | [**`storytime/`**](storytime/) | **Audited.** Actor-journey reports: what the product actually delivers to each person who uses it, the features its own data is asking for, and the gaps nobody could see from inside. |
| — | [**`screenshots/`**](screenshots/README.md) | **December 25, 2026.** The 31 screens cover visitors, lenders, borrowers, partners, staff and developers in five languages. See the [team profile](screenshots/README.md#team-detail). |
| — | [`kiva_api_compatibility.md`](kiva_api_compatibility.md) | How the Kiva-compatible API surfaces map to the real ones. |

New to this methodology? [`storytime/README.md`](storytime/README.md) explains
LSSD and defines its vocabulary — surface, truth, reveal, ladder, compendium and
the rest — for readers who have never encountered it.

Also at the repository root: [`IMPLEMENTATION_LOG.md`](../IMPLEMENTATION_LOG.md)
(the per-phase build log) and [`README_PLANNING.md`](../README_PLANNING.md) (the
original planning bundle's own README).
