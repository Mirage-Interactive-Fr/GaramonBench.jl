# GaramonBench.jl

GaramonBench.jl is a reproducible benchmark harness for geometric algebra
workloads. It records inputs, seeds, source revisions, machine information,
correctness checks, raw samples, and derived plots through DrWatson. The
package includes Garamon.jl strategies and matched C++/Julia routes. Other
GA libraries are added only for mathematical workloads they can implement
and validate.

The accompanying article is a methods manuscript with qualified partial
warm-time panels, validation-only cards, and empty result slots. Its planned
full-episode and cross-library comparisons require separate evidence.

## Install

Use Julia 1.13:

~~~julia
using Pkg
Pkg.develop(url="https://github.com/Mirage-Interactive-Fr/GaramonBench.jl.git")
using GaramonBench
~~~

The package pins the Garamon C++ source and optional third-party GA sources
as Julia artifacts. CMake, Clang, Ninja, and Eigen come through Julia binary
dependencies. A manual C++ clone is unnecessary for the packaged workflows.
The resolved Manifest.toml should accompany a shared campaign.

Garamon.jl and GaramonBench.jl development checkouts belong under
~/.julia/dev. Set GARAMON_JULIA_ROOT only when a different local Garamon.jl
checkout is intentionally used.

## Launch the complete technique campaign

From the repository, the self-contained launch is:

```sh
julia scripts/bench.jl
```

An absolute script path also works from any working directory. The script
activates and instantiates its own project before importing dependencies,
then uses DrWatson `@quickactivate`. Native workers use `quickactivate` and
verify both their project and the loaded GaramonBench checkout. The CPU/GPU
thread protocols are selected automatically.

```sh
julia scripts/bench.jl --allow-source-changes
julia scripts/bench.jl --preflight --ids=17 --gpu=off
julia scripts/bench.jl --external-preflight
```

The external preflight resolves and verifies every pinned external source
with Julia's artifact manager. It checks one Float32 EGA3 product in
Garamon C++, GAL, Versor, Klein, GATL, gafro and Grassmann.jl.
No benchmark samples are collected. The
progressive launcher runs this check after its initial PDF refresh and
continues if a library fails. See `preflight/external-ga.toml` and the per-library
logs for separate installation and adapter statuses.

Use `--output=PATH` to select an archive and repeat the same options to resume.
`--help` lists the options. The default measurement command assumes the
dedicated machine has been reserved for the campaign.

For an existing campaign, keep its exact archive path. For example:

```sh
git pull --ff-only
julia scripts/bench.jl --allow-source-changes --output="$HOME/.julia/dev/GaramonBench/data/garamonbench/output-fallback/run-001-d51d8c7b9776"
```

All validated cases are verified and skipped. The first pending case resumes;
an unfinished case is retried. Do not delete the archive. `--ids=17` limits
a run to that technique; omit it to continue the full campaign. Ctrl-C retains
validated work, and repeating the same command resumes it.

To continue the campaign while technique 38 is deferred, run from the project root:

~~~sh
julia scripts/bench.jl --allow-source-changes --exclude-ids=38
~~~

The exclusion applies to this launch's preflight and measurement workers,
including the requeue of resource-excluded cases. The article can still use
technique 38's validated measurements. The launch report records
`excluded_ids = ["38"]`. Omit `--exclude-ids` on a later launch to include it
again. Several IDs can be listed with commas.

### Benchmark triage

The December 15 review uses all qualified results in the supplied report.
Keep dense storage (01), reusable workspaces (09), and factored bivector
reflections (17) for the workloads on which they were measured. Keep the
exact grade filter (05) and XOR queries (06) as specialized candidates.
The benchmark controls (02, C3 and E3) remain available for calibration and
library comparisons.

Keep a measured route with an unfavorable median only when the report
identifies repeatable gains over a recognizable workload range. The
materialized trie (21) qualifies in dimensions six and seven. The
precompilation catalogue (15) is parked with the other rejected routes.
Controls, pending routes and approximate-output results have separate
criteria. The parked IDs in `src/progressive.jl` are excluded from
progressive scheduling and PDF publication. Their archives are retained.

The continuation script runs the three new follow-ups and resumes the Garamon
C++ and external library comparisons against the existing archive. Each
follow-up has a separate case grid and keeps the original measurements.

~~~sh
julia scripts/bench.jl --allow-source-changes --ids=K5,K6,U1,C3,E3
~~~

- K5 repeats all sixteen bivector combinations on broad and localized
  inputs, with three new seeds and dimensions up to 12.
- K6 varies the number of requested coefficients and compares dense and
  sparse products, prepared plans, workspace reuse and targeted queries.
- U1 checks the scalar Pfaffian on less regular chains in exact rational
  arithmetic, with and without precomputed contractions.

Use the paired samples and setup stages to decide whether an extra technique
earns its place. Compare it with the simpler variant on identical cases,
and examine both warm execution and a complete episode including setup.

### Dimension-ordered continuation

The no-argument handoff script saves the existing campaign in a sibling
archive directory before invoking `julia scripts/bench.jl --progressive`.
The original campaign remains the active archive. The controller republishes
its verified results first, advances through supported dimensions in
ascending order and runs the shorter grids first inside each dimension.
Measurements remain sequential to preserve the isolated timing condition.
The article updates as each dimension contributes evidence and after new
fresh-process measurements. A failed PDF build does not stop measurements.

Refinements for 05, 06, 08, 09, 14, 16, 19, 21, 35, 38, K5 and K6 use additional
seeds and separate subarchives under `benchmark/_refinement`. They preserve
the case identities of the previous grids. A same-scenario median below 0.95
at one tested dimension and above 1.05 at another triggers a midpoint when
both endpoints have three samples from distinct seeds. This margin only
triggers more measurement. Smaller measured gains remain visible. Resource
failures stay visible in the journals without extrapolating across them.

Fresh-process probes are kept separately in `cold/`. Three launches per route
and reference report total elapsed process time and first-call time for the
same case. The reference setup uses the adapter's reference preparation
contract, which can include preparation shared with the candidate. The
process time includes package loading and native adapter setup where
applicable. See `dimension-progress.toml` for slices requiring attention.

The cold appendix pairs the setup and first call of each probe with the
verified warm median of that exact case, when present. E3 probes cover each
scheduled library and operand pattern. K6 probes sample both operations
and their compatible routes at representative dimensions. Their direct
Garamon.jl fresh-process reference is shared between matching routes.
Refinement also triggers when the matched-scenario median ratio changes
by at least a factor of two, even on the same side of parity. When adjacent
dimensions diverge, missing neighbors within the surveyed range are
queued. K6 explicitly crosses the 64/65 and 128/129 mask boundaries.
Its small-dimension grid distinguishes Euclidean, mixed and degenerate
metrics and adds 3D PGA in algebra dimension four and 3D CGA in an
orthogonal basis of signature (4,1) in algebra dimension five.

The progressive GPU route starts at dimensions 2 through 8 in order.
It compares packed CPU, resident CUDA with owned host output, and full
CUDA transfers using pageable or pinned output. Each branch uses the
same independent product oracle and the direct CPU reference. External
CPU measurements from E3 are kept separate from this device workload.

### Memory-limited cases and terminated workers

To install updates and restart from zero, first stop the previous campaign.
The following command **permanently deletes every entry inside this checkout's
`data/` working directory**, including processed results and baseline caches,
then launches the default campaign again:

```sh
cd "$HOME/.julia/dev/GaramonBench" &&
git pull --ff-only &&
julia --startup-file=no -e 'root=joinpath(homedir(),".julia","dev","GaramonBench","data"); islink(root) && error("Refusing a linked data directory"); mkpath(root); foreach(path -> rm(path; recursive=true), readdir(root; join=true))' &&
julia scripts/bench.jl
```

The script activates and instantiates the pinned environment. To resume the
new default campaign, rerun only `julia scripts/bench.jl`; do not repeat the
deletion command. Add `--allow-source-changes` only when accepting a later
code/dependency update for an existing archive. Published figures and PDFs
outside `data/` are derived artifacts; they are not used as timing inputs.

The technique campaign continues when a case exceeds its configured controller
RSS budget. It records that case under `benchmark/<id>/budget-skips/` with the
exact input parameters, measured RSS, limit, and source revision. The worker
exits and the controller starts a fresh process for the next pending case.
Validated cases and shared baseline measurements remain available; incomplete
samples are never published as measurements. No extra launch flag is needed.

The same policy covers host-memory admission before local worker creation,
Julia `OutOfMemoryError`, CUDA `OutOfGPUMemoryError`,
and CUDA driver out-of-memory, illegal-address, and launch-resource errors.
CUDA is optional; CPU workers do not import it for error classification.
Each exclusion records its actual category. An illegal-address failure is
reported as a GPU memory error, not as proof that VRAM capacity was exhausted.

Before each case, an atomic `active-case.toml` journal identifies its full
parameters, source revision, worker PID, and unique launch token. If the worker
is killed (including SIGKILL), the surviving controller records the interrupted
case and continues in a fresh worker. Completed evidence is verified and kept.
A signal alone does not prove an OOM kill: the report explicitly says
`memory_cause_confirmed = false`. Unrelated processes are never terminated;
only the worker's private process group and processes carrying its exact unique
launch token are cleaned up. This also covers detached local Julia workers.

If termination happens before a case can be identified, or memory is unavailable
during setup/preflight, the affected route/stage is reported as
`resource_unavailable` and the other techniques continue. Its unmeasured cases
remain unmeasured. A preflight resource failure prevents measurement of that
route on this launch. Ctrl-C and SIGTERM retain their pause/interruption behavior.
The controller must remain alive for automatic continuation; if the system kills
the controller itself or reboots, rerun the same command to resume.

To resume, repeat only the launch command with the same archive path; never
repeat the data deletion command.
Recorded memory exclusions are skipped on subsequent resumes. Progress reports
use `complete_with_budget_skips` to distinguish a finished campaign with
exclusions from a campaign in which every case produced validated measurements.
Each exclusion is an observation at a case boundary on this machine, not a
claim that the mathematical strategy necessarily requires that much memory.
For plots with measured cases, red crosses identify memory exclusions without
assigning them a timing ratio; their parameters and reasons are exported in
`budget_skips.csv`, including CPU/GPU error category or termination signal.
A route with no validated measurements keeps its placeholder. Route/stage
resource failures and their child logs also appear in `launch-progress.toml`.
Oracle failures, damaged archives, and other errors still stop the affected stage.
The RSS guard is checked at stage boundaries; it is not a hard operating-system
memory cap.

At the end of each technique with qualified measurements, the script refreshes
the per-case CSV exports, the corresponding article figure, and the compiled
article PDF automatically (`update_article=true`). Techniques with excluded
cases show their exclusions alongside measured cases. A technique with no
qualified timings retains its placeholder. The methods manuscript is not
rewritten with numerical commentary. LaTeX failures are reported separately in
`article_status` / `article_failure`; raw validated measurements remain intact.
Figure generation and LaTeX compilation are synchronous between measurements:
the next case or technique starts only after that update returns. No article
compiler is launched in the background while a benchmark kernel is being timed.

On the dedicated machine, use Julia 1.13 and launch the controller with
automatic threads:

~~~sh
julia --startup-file=no -t auto --project="$HOME/.julia/dev/GaramonBench"
~~~

Then:

~~~julia
using GaramonBench
bench(campaign=:techniques, isolated=true)
~~~

The default output is `~/.julia/dev/GaramonBench/data/garamonbench/techniques-dedicated-001`
when installed with `Pkg.develop`. No system directory or administrator
privileges are required. To use another writable location, pass
`output=joinpath(homedir(), "garamonbench", "run-001")` and reuse that exact
path when resuming.

The full launch includes three additional archives under `benchmark/`:

- `E3` calibrates the Float32 EGA3 geometric product with standard
  Garamon.jl, Garamon C++, GAL, Versor, Klein, GATL, gafro and Grassmann.jl.
  The optimized Julia routes compare against the standard Julia product
  on the same input. The progressive launcher adds single-axis and
  staggered two-coordinate inputs to the full-support cases and reuses
  validated results from older E3 archives. Klein uses planes through the
  origin. gafro uses vectors in the Euclidean subalgebra of its conformal
  model. GATL's Clang compatibility edits are applied to a temporary copy
  of the pinned headers. Grassmann uses its pinned artifact source in an
  isolated Julia environment prepared once per worker.
  New routes share the direct Julia baseline when the actual coefficients,
  metric, output, precision, sample count and execution context match.
  Figure E3 uses archived direct Julia measurements for matching cases.
  Its full-support panel shows all libraries. The sparse panels show the
  two Garamon references and external routes that lead at a measured batch size.
  At higher dimension, a Garamon C++ reference outside the supported
  contract has no timing. Large compatible attempts are bounded. A
  validated warm batch at least 100 times slower than direct Garamon.jl
  and taking at least 100 ms stops the remaining cases in that C++ group.
  Time limits and this stop reason are recorded under its reference
  archive. Completed paired timings remain available.
- `C3` sweeps Float16, Float32, Float64 and BigFloat for Garamon.jl, with
  Garamon C++ in the Float32 and Float64 panels. The `precision` axis and
  `bigfloat_bits` (default 256) are in
  `config/cross_library_oracle_preflight.toml`. To narrow the C3 sweep,
  set `benchmark_grid.precision` for C3 in `config/techniques.toml`
  before creating its archive, or use a separate archive for a changed grid.
- `K4` runs all sixteen subsets of dense storage, reusable workspaces,
  factored reflections and Givens rotations on one exact bivector workload.
  It uses dimensions 3, 5 and 8, batch sizes 1 and 32, and two seeds.

The article uses the qualified cases from these archives. External plots
show warm nanoseconds per product after operand preparation. The factorial
plot shows the paired warm-time ratio against the all-off reference.

The dedicated launch also runs generated Garamon C++ as a second reference
for compatible cases in their original dimensions and metrics. These runs
use the same fixture generator and check the requested coefficients against
the original independent oracle. They support the product, wedge,
contraction, and product-chain contracts covered by the native adapter.
Generated builds are budgeted up to dimension 20. Their inputs and result
types match the corresponding case. If a metric build or oracle check fails,
the worker reports that group and continues the campaign. Reference timings
are resumable under `cpp-reference/<technique>/<dimension-and-signature>/`.
The article adds a C++ panel and summary CSV columns wherever both timings
qualify on the same machine.

If an explicitly requested new output directory is denied by filesystem
permissions, the code warns and selects a deterministic directory under
`data/garamonbench/output-fallback/`. Repeating the original call resolves to
the same fallback. Existing nonempty directories are never redirected: write
access must be restored before their archived campaign can resume.

The controller selects native environments and thread counts automatically.
The current registry uses one thread for ordinary routes, four threads for
route 27, and the CUDA environment for route 29. The controller's `-t auto`
does not change these declared measurement protocols. Groups run sequentially
to avoid competing benchmark workloads. Each technique gets a fresh native
process, so earlier grids cannot leave JIT code or allocator state in later
techniques. Admission uses current resident memory on Linux; reported peak
RSS remains the historical process peak. BLAS and OpenMP subprocesses use one
thread. Each archive records the actual Julia threads, worker identity, machine
and environment. The process route creates and removes its own Julia worker.

`gpu=:auto` checks CUDA and explicitly records a skipped GPU route if no
functional device is present. Use `gpu=:required` to require GPU coverage,
or `gpu=:off` for a CPU-only campaign. Optional GPU dependencies are installed
before measuring any group. No manual activation of the CUDA environment is
needed. Inspect `technique_launch_plan()` to see the groups without running.

For a correctness-only screen of the launcher:

~~~julia
run_technique_campaign(joinpath(pkgdir(GaramonBench), "data", "garamonbench", "preflight-001");
                       phase=:preflight, ids=["01", "27", "29"])
~~~

The complete benchmark performs a minimal preflight first. It does not repeat
the preparation machine's PerfChecker optimization pass. `phase=:profiles`
is available separately when profiling is explicitly requested.

Press Ctrl-C to stop. Repeat the same `bench` call with the same output path
to resume; validated cases and shared baselines are checked and skipped.
ProgressMeter displays each active route's count and ETA. The controller
records stage completion in `launch-progress.toml`; each route retains its
own detailed checkpoint. Keep the same sources, settings and machine when
resuming. By default all raw data are retained. Qualified figures and the
article update after each completed route; `article_every_cases=100` enables
intermediate updates during longer routes.

An ordinary failure prints its actual cause beside the technique ID and in
the final stage summary. Only Ctrl-C is labelled interrupted. Detailed reasons
are retained in `benchmark/bench-progress.toml` and each route's `progress.toml`.
Each native process also retains the last 64 KiB of combined terminal output
in the campaign's `logs/` directory. `launch-progress.toml` links the log for
every completed or failed stage. A failed launch includes the technique ID,
exit code and child error in its final exception; inherited environment
variables are not dumped by the controller.
For paired timings, the case deadline is at least one hour
(`paired_case_min_seconds=3600`). It accounts for the first strategy and
reference executions and allows twice the estimated cost of all requested
samples and final verification, capped at six hours
(`paired_case_max_seconds=21600`). Before final verification, measured warm costs
refresh the remaining allowance to account for observed GC variation. The
requested sample count stays unchanged. Each verdict records the nominal
and effective deadlines. Memory and exact-output checks stay enforced.
Time checks run at stage boundaries, and BenchmarkTools checks its deadline
between samples; an individual kernel call is not forcibly preempted. Reaching
the deadline fails the unfinished case instead of publishing fewer samples.
The failure and child log are saved, and earlier validated cases stay resumable.
After updating source code, explicitly allow resuming the existing archive:

```julia
bench(campaign=:techniques, isolated=true, allow_source_changes=true)
```

Use the same `output` if you previously supplied one. The default remains
strict. The override accepts source and dependency environment changes;
it never bypasses scenario, seed, machine or completed-artifact checks.
Validated cases are skipped, original snapshots remain intact, and new source
and environment snapshots are added under `revisions/<signature>/`. New case
completion records and technique summary CSVs identify their execution
revision; article provenance marks campaigns with mixed revisions. The minimal
oracle is rerun on the new code before a changed technique preflight is accepted.
Shared baselines for new cases use the new revision's identity. Existing
case/baseline pairs retain their original measurements.

## Run and resume the EGA3 comparison

From Julia:

~~~julia
using GaramonBench
bench()
~~~

`bench()` without `campaign=:techniques` retains the separate EGA3
whole-library comparison described here.

This runs an oracle preflight and then measures the same EGA3 vector-product
requests with Garamon.jl, GAL, and Versor. The resulting whole-library
comparison does not isolate a language effect because the internal
strategies differ. The run writes a CSV summary and a vector PDF chart.
A default run is marked exploratory; its timings do not populate the
article.
ProgressMeter.jl shows separate preflight and benchmark bars
with counts and an ETA. Repeating the same call after an interruption starts
the bars at the number of validated cases in the archive. The ETA uses cases
finished since this launch, so it is approximate when case sizes differ.
Use `show_progress=false` to suppress the bars in redirected logs.

On the dedicated machine, after confirming it has no competing workload:

~~~julia
bench(isolated=true)
~~~

The isolation flag records the operator's declaration. This historical
standalone comparison still writes its own CSV and PDF chart. The
article's cross-library figures use the dedicated campaign's E3 and C3
archives.

To place data on a dedicated volume:

~~~julia
bench(output=joinpath(homedir(), "garamonbench", "run-001"), isolated=true)
~~~

`bench()` keeps every raw sample, source snapshot, preflight archive and
intermediate by default. To remove only unfinished staging contents after a
completed run, use `bench(output=joinpath(homedir(), "garamonbench", "run-001"),
isolated=true, cleanup=:temporary)`. To retain only the verified CSV summary,
figure, article PDF and their hashes, use `cleanup=:paper`. The same option
can be supplied when resuming an already completed run; completed cases are
checked and skipped before cleanup. A later call on a compacted directory
returns its verified final results without trying to recreate deleted cases.

The cleanup operation is also available separately:

~~~julia
cleanup_bench_data(joinpath(homedir(), "garamonbench", "run-001"); mode=:paper)
~~~

`:paper` removes the preflight and benchmark archives only after checking the
completed campaign, the CSV, the figure, the article PDF, and their hashes.
The detailed samples and source snapshots cannot be audited after this
compaction. Use a new output directory to measure again. The package's
technique campaigns remain fully retained until their own figures and article
outputs are qualified; this cleanup function does not delete them.

Raw campaigns, exploratory outputs, profiling captures, and temporary build
products under `data/garamonbench` remain ignored by Git. A complete isolated
run also copies its qualified article table and provenance to
`data/processed/garamonbench/external-ga-vectors/<signature>/<archive-id>/`.
These processed CSV and TOML files are **not ignored** and can be committed
with the article. Generated PDFs remain ignored, as required by the repository
policy. The processed table is written only after every library route passes
its oracle and the article artifacts are verified.

Resume an interrupted run by repeating the same call with the same output
path, project, sources, configuration, and machine. Completed cases are
rechecked and skipped; incomplete cases are rerun. A new machine needs a new
results directory. Source changes can be accepted with
`allow_source_changes=true`, including for the external comparison. The campaign uses a recorded common
seed. Preparation and compilation are separated from product timing.

The default DrWatson layout is:

~~~text
data/garamonbench/external-ga-vectors/<condition>/
    preflight/
    benchmark/cases/<case-id>/samples.csv
    summary.csv
    report.toml
plots/garamonbench/external-ga-vectors/<condition>/<signature>/<archive-id>/
    ega3_vector_libraries.pdf
    qualified_ega3_vector_libraries.pdf  (completed isolated run only)
papers/garamonbench/external-ga-vectors/<condition>/<signature>/<archive-id>/
    Garamon_research_article_2026-09-27_en.pdf
papers/Garamon_research_article_2026-09-27_en.tex
papers/Garamon_research_article_2026-09-27_en.pdf
~~~

The last PDF is the current canonical article build. An isolated completed
run updates it. LaTeX compilation requires TeX Live and latexmk. Generated
PDFs and the data and plot directories are ignored by Git.

## Other strategies

The technique registry is in config/techniques.toml. It distinguishes
implemented routes, prototypes, and research proposals. The pairwise
mathematical composition matrix is in config/compatibility_matrix.csv;
its conditions are in the same TOML registry. Neither file asserts a
performance ranking.

The registered technique workflow uses the same DrWatson archive structure.
Choose a campaign name once and reuse it when resuming:

~~~julia
using GaramonBench, DrWatson
root = DrWatson.datadir("garamonbench", "techniques-dedicated-001")
preflight = joinpath(root, "preflight")
run_technique_smoke(preflight)
run_technique_profiles(preflight, joinpath(root, "profiles"))
run_technique_bench(preflight, joinpath(root, "benchmark"))
~~~

`run_technique_bench` shows a ProgressMeter.jl bar for each active route.
On restart, each bar starts at that route's validated case count;
fully completed routes are skipped. The ETA is recalculated from the current
run and may change substantially as dimensions and strategies vary. Pass
`show_progress=false` to disable the bars.

The smoke run checks one oracle case per registered route. A passed case
creates a vector validation card beside that method in the article, with no
timing or speed claim. Profiling captures
bounded PerfChecker diagnostics on that case. The benchmark runs the full
parameter grid only after a matching smoke archive exists. Each route has its
own resumable directory; completed cases are verified and skipped when the
benchmark call is repeated. An incomplete PerfChecker capture requires a new
profile output directory. Use `ids=["12", "13"]` on any of these functions to
select routes. Run CPU routes from the package environment with their
registered thread count; GPU routes require the package's `gpu/` environment.
When running from `gpu/`, keep the same archive in the main project's
DrWatson data directory:

~~~julia
root = DrWatson.datadir(joinpath(pkgdir(GaramonBench), "data",
    "garamonbench", "techniques-dedicated-001"))
preflight = joinpath(root, "preflight")
run_technique_smoke(preflight; ids=["29"])
run_technique_profiles(preflight, joinpath(root, "profiles"); ids=["29"])
run_technique_bench(preflight, joinpath(root, "benchmark"); ids=["29"])
~~~

Routes that declare the same exact generated inputs share one measured
Garamon.jl baseline. Its samples are stored under `benchmark/_baselines/` and
referenced by later route cases, so the baseline is not measured again. Resume
and archive audit verify the reference and its content hash. Transfer the
complete `benchmark/` directory, including `_baselines/`, to preserve these
references. Routes without a proved common input identity retain separate
baseline measurements.
Inspect `technique_bench_plan()` for route case counts before starting a large
campaign. The article currently has 54 result slots, one per scheduled route.
Preflight cards fill empty slots temporarily; only qualified completed
performance data from the dedicated machine may replace them with benchmark
figures.

After each completed technique, `run_technique_bench` exports its paired
timing summary to `data/processed/garamonbench/techniques/`, with a parameter
table and provenance. It renders a CairoMakie vector PDF in the method's
existing article slot and compiles the article. Each point compares the
strategy with its Garamon.jl baseline on the same inputs. The CSV retains
the uncapped ratios.
Each qualified figure also receives a data-specific caption explaining its
color and marker axes; the manuscript cites every technique figure beside
the corresponding method discussion. The caption distinguishes the warm-time
measurement from preparation, memory, and full-episode comparisons still planned.
Pass `article_every_cases=100` to refresh during a long route using only its
completed, oracle-validated cases. The plot title reports partial coverage.
Pass `update_article=false` to postpone rendering. A completed campaign can
be called again to regenerate its article artifacts without rerunning cases.
To regenerate every available qualified plot and the article from an existing
archive, without running any experiment, use the same output directory as the
campaign:

~~~sh
julia scripts/bench.jl --refresh-article --output=/path/to/existing/campaign
~~~

Every Julia-managed article build regenerates the English results overview
after the abstract. It uses checksum-verified paired summaries matched to
the detailed figures in that build. The overview includes selected
dimension plots, a table of all verified techniques, coverage counts, and
links to the detailed figures. Unanimous measured windows use the equality
threshold. The 10% column describes effect size within mixed or limited
results. Its short highlights paragraph names measured dimensions and reports
their median warm-time ratios for the highlighted techniques. Use the refresh
command above for an article-only rebuild, including
when new completed measurements have arrived.

On benchmark resume, the controller performs this article refresh first,
before preflights or timing workers start. If rendering or LaTeX compilation
fails, the controller reports the error and continues the benchmark. The
refreshed plots distinguish varying scenario axes by color and marker; the
derived CSV also exposes those axes.
Stopping with Ctrl-C retains completed cases. After an output-code update,
resume with the original command and `--allow-source-changes`; validated cases
are checked and skipped. Keep the same `--output` and any original `--ids` or
`--gpu` options. This does not reset the campaign or delete raw measurements.

The configurations under config/ and adapters under adapters/ define
oracle preflights, CPU and GPU routes, matched C++/Julia kernels, cache
policies, sparse and dense storage, targeted outputs, workspaces, and
structured special cases. Use the supplied CLI to inspect or run a chosen
configuration from the package root:

~~~sh
julia --startup-file=no --threads=1 --project=. scripts/garamonbench.jl list config/julia_products.toml
julia --startup-file=no --threads=1 --project=. scripts/garamonbench.jl run config/smoke.toml /path/to/results
~~~

The full campaigns are intended for a dedicated machine. Every strategy
is first checked against its declared output contract and independent
oracle. PerfChecker diagnostics and extensive crossed benchmarks follow
qualification. Sparse high-dimensional requests, dense small algebras,
stable and changing supports, general metrics, reuse horizons, CPU thread
counts, and GPU residency are separate workload axes. A C++/Julia speed
comparison is made only for matched algorithms and outputs.

## Provenance and integrity

A campaign records its configuration, seed, machine snapshot, Julia
environment, source identity, case status, oracle verdict, and raw samples.
The archive audit can detect a changed source or incomplete case. Removing
archived source snapshots prevents a full historical integrity check, even
when timing CSV files remain. Do not reuse timing samples from a different
machine as if they were local measurements.

The article's unqualified performance slots are deliberate. Preflight cards
report oracle coverage without timings. A performance plot is published only
after its generating case set is qualified; exploratory timings are never
inserted automatically into the manuscript.

CPU and GPU article artifacts use the package's `plots/` and `papers/`
DrWatson directories, regardless of the active Julia environment. Each LaTeX
build compiles in a private temporary directory, then atomically publishes
the completed PDF. Independent preflights can therefore refresh the article
concurrently without sharing compiler output files.

## V50: registered campaign coverage

Every registry entry has executable code, an independent bounded oracle gate, a resumable parameter grid and its own article figure slot. These gates do not assert a performance ranking or correctness of every future parameter combination. Native PerfChecker probes recorded on earlier revisions remain historical evidence; captures used to qualify a run must match the archived source identity.

The dedicated campaign schedules 56351 cases before optional user restrictions. `benchmark_grid` overrides extend the one-case preflight without changing its case identity. The full rational sandwich at high ambient dimension is reserved for the dedicated machine and has an explicit expansion budget.

| ID | Route | Code | Oracle | Scheduled cases | Figure slot |
|---|---|---|---|---:|---|
| 01 | dense-global | implemented | bounded | 132 | 01 |
| 02 | sparse-supports | implemented | bounded | 78 | 02 |
| 03 | grade-blocks | implemented | bounded | 168 | 03 |
| 04 | targeted-recursion | implemented | bounded | 84 | 04 |
| 05 | exact-grade-filter | implemented | bounded | 84 | 05 |
| 06 | xor-join | implemented | bounded | 84 | 06 |
| 07 | join-three | implemented | bounded | 84 | 07 |
| 08 | prepared-plans | implemented | bounded | 78 | 08 |
| 09 | workspaces | implemented | bounded | 78 | 09 |
| 10 | lru-plan-cache | implemented | bounded | 504 | 10 |
| 11 | roulette-plan-eviction | implemented | bounded | 12600 | 11 |
| 12 | tinylfu-plan-admission | prototype | bounded | 1512 | 12 |
| 13 | sieve-plan-eviction | prototype | bounded | 504 | 13 |
| 14 | jit-code-generation | implemented | bounded | 60 | 14 |
| 15 | precompilation-catalogue | prototype | bounded | 21 | 15 |
| 16 | dag-subexpression-sharing | implemented | bounded | 4 | 16 |
| 17 | factorized-blades-versors | implemented | bounded | 288 | 17 |
| 18 | active-coordinate-subspace | implemented | bounded | 2 | 18 |
| 19 | exact-tensor-train | prototype | bounded | 42 | 19 |
| 20 | weighted-zdd | prototype | bounded | 72 | 20 |
| 21 | materialized-trie | prototype | bounded | 60 | 21 |
| 22 | clifford-matrix-gfft | prototype | bounded | 348 | 22 |
| 23 | egraph-rewriting | prototype | bounded | 680 | 23 |
| 24 | deferred-exact-replay | prototype | bounded | 648 | 24 |
| 25 | approximate-pruning-roulette | prototype | bounded | 35 | 25 |
| 26 | analytic-triple-selector | prototype | bounded | 78 | 26 |
| 27 | cpu-threads-simd-batches | implemented | bounded | 2 | 27 |
| 28 | cpu-processes | prototype | bounded | 288 | 28 |
| 29 | gpu-kernels-transfers | prototype | bounded | 4 | 29 |
| 30 | blade-masks-combinatorial-index | implemented | bounded | 28 | 30 |
| 31 | binary-support-rank | prototype | bounded | 168 | 31 |
| 32 | invariant-sectors | prototype | bounded | 3240 | 32 |
| 33 | radical-nilpotence | prototype | bounded | 432 | 33 |
| 34 | short-polynomial-identity | prototype | bounded | 5376 | 34 |
| 35 | pfaffian-scalar-chain | prototype | bounded | 216 | 35 |
| 36 | cross-gram-rank | prototype | bounded | 4320 | 36 |
| 37 | fermionic-gaussian-operators | prototype | bounded | 1440 | 37 |
| 38 | givens-basis-change | prototype | bounded | 2880 | 38 |
| 39 | signed-disjoint-convolution | prototype | bounded | 540 | 39 |
| 40 | bilinear-kernel-synthesis | prototype | bounded | 360 | 40 |
| 41 | verified-superoptimization | prototype | bounded | 1080 | 41 |
| 42 | wavefront-recursion | prototype | bounded | 8064 | 42 |
| 43 | adaptive-radix-tree | prototype | bounded | 1008 | 43 |
| 44 | multimodular-crt | prototype | bounded | 4590 | 44 |
| 45 | filtered-adaptive-precision | prototype | bounded | 2430 | 45 |
| 46 | propagated-structural-certificates | prototype | bounded | 1440 | 46 |
| K1 | K1 | prototype | bounded | 78 | K1 |
| K3 | K3 | prototype | bounded | 39 | K3 |

Dimension limits follow the output contract, mask representation and oracle budget. Catalogue requests cover the trained EGA3 algebra and untrained/changing 4D contexts; they are not a general-dimension catalogue. The full-coefficient tensor-train grid is restricted to dimensions 2–8 because its independent oracle enumerates all blade pairs. The materialized trie uses UInt64 masks up to dimension 64. Large ambient-dimensional Pfaffian chains keep the active vector span small so the full-output oracle remains tractable.

The radical-inverse route varies ambient dimension, radical size, active nonradical coordinates, metric and coefficient phase. Ordinary Garamon.jl general `inv` is limited to five coordinates. Above that ambient dimension its baseline operates in the exactly isomorphic active coordinate subalgebra of at most five axes and embeds the complete inverse back. This restriction is explicit; no general high-dimensional inverse performance claim is implied.

Run the boundary gates without timing samples using `julia --project=. --threads=1 test/campaign_variants.jl`. Optional subsets are selected with `GARAMONBENCH_VARIANT_IDS`; values `28` and `15` exercise real workers and native catalogue reloads respectively. These remain correctness gates, not benchmarks.
