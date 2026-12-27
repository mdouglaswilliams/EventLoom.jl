# Continuous Simulation Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let EventLoom processes work continuously, integrating differential equations between discrete events, and port the Racket ingot furnace model.

**Architecture:** A pure Runge–Kutta–Fehlberg 4(5) integrator (`src/Integrator.jl`) knows nothing of simulations. `src/Continuous.jl` holds each simulation's continuous state (created lazily, so discrete models never touch it), the `@work_continuously` macro, derivative evaluation and crossing detection, and `_advance!`, which `_run!` calls before taking the next discrete event. Continuous variables are ordinary `Variable{Float64}`s with two extra fields.

**Tech Stack:** Julia 1.10+, Test, Documenter; Distributions and Plots for the example only.

**Spec:** `docs/superpowers/specs/2026-12-27-continuous-simulation-design.md` (read it with this plan; it is the authority on behavior).

## Global Constraints

- Julia 1.10 or later. No new entries in `[deps]` of `Project.toml`.
- A model with no continuous variables must run as fast as now: `benchmark/event_list.jl` and `benchmark/bank_model.jl` within run-to-run noise of the baseline recorded in Task 1.
- No existing test may change behavior; the existing 982 tests keep passing.
- Defaults, as Racket's: adaptive steps, `abstol = 1e-6`, `reltol = 0.0`, `initial_step = 1e-6`, `max_step = Inf`, `step = nothing` (adaptive).
- Step-size controller: safety 0.9, growth at most ×5, shrink at least ×0.2 (that is, never below a fifth).
- Crossing time tolerance: `max(1e-10 * h, 1e-12)`, h the step being refined; also the floor on step size near a crossing.
- Continuous variables are `Variable{Float64}`; `data` must be `:accumulate`.
- Commit messages end with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
- Docs prose follows the existing pages: plain, short sentences.

## Review Focus

1. **A derivative body that reads a variable of a process that has stopped working continuously** (model-3's ingots reading the furnace after it ends): it must read the variable's last value, not a stale trial value. Test in Task 3.
2. **An event at exactly the same time as a crossing**: the crossing's process and the event both run at that time, the clock never goes backwards. Test in Task 4.
3. **A process that starts working continuously while integration is between events** (started by an event at time t): the integration from t includes it. Test in Task 3.
4. **`start_simulation(until = t)` mid-integration, then a second `start_simulation()`**: the values at t are exact and the continued run carries on from them. Test in Task 5.
5. **A condition that is already true when `@work_continuously` is reached**: returns at once, the clock doesn't move, no integration step happens. Test in Task 3.

---

### Task 1: The integrator

**Files:**
- Create: `src/Integrator.jl`
- Modify: `src/EventLoom.jl` (include it before `Simulation.jl`)
- Create: `test/continuous.jl`; Modify: `test/runtests.jl` (add `include("continuous.jl")` after the final `end`)

**Interfaces:**
- Produces:
  - `mutable struct RKF45` with work buffers for dimension `n`: `RKF45(n::Int)`; `resize!(w::RKF45, n::Int)`.
  - `rkf45_step!(f!, w::RKF45, t::Float64, y::Vector{Float64}, h::Float64) -> Float64`: one step of size `h` from `(t, y)`. `f!(dydt, t, y)` fills `dydt`. Writes the 5th-order solution to `w.ynew`, the derivative at `(t, y)` to `w.f0`, and returns the error ratio `max_i |y5_i - y4_i| / (abstol + reltol * |y_i|)` using `w.abstol`, `w.reltol` (fields of `RKF45`, defaults 1e-6 and 0.0).
  - `next_step(h::Float64, ratio::Float64) -> Float64`: `h * clamp(0.9 * ratio^(-1/5), 0.2, 5.0)`, with `ratio == 0` giving `5h`.
  - `hermite!(out, t0, y0, f0, t1, y1, f1, t)`: cubic Hermite interpolation of each component at `t`.

- [ ] **Step 1: Record the speed baseline**

Run: `julia --project=. benchmark/event_list.jl` and `julia --project=. benchmark/bank_model.jl`
Write the "ns per event" column and both medians into the PR description notes (a scratch file outside the repo is fine). They are the baseline for Task 7.

- [ ] **Step 2: Write the failing tests** in `test/continuous.jl`, in `@testset "Integrator"`:

```julia
using EventLoom: RKF45, rkf45_step!, next_step, hermite!
@testset "Integrator" begin
    @testset "one step of exponential decay is accurate" begin
        w = RKF45(1); f!(d, t, y) = (d[1] = -y[1])
        ratio = rkf45_step!(f!, w, 0.0, [1.0], 0.1)
        @test w.ynew[1] ≈ exp(-0.1) atol = 1e-9
        @test 0 <= ratio < 1
    end
    @testset "stepping to t = 10 tracks exp(-t) and a harmonic oscillator" begin
        # Adaptive loop in the test: accept when ratio <= 1, h = next_step(h, ratio)
        # Decay: y(10) ≈ exp(-10) within 1e-6. Oscillator y'' = -y, y(0) = (1, 0):
        # y(2π) ≈ (1, 0) within 1e-5.
    end
    @testset "next_step grows at most 5 times and shrinks at most to a fifth" begin
        @test next_step(1.0, 0.0) == 5.0
        @test next_step(1.0, 1e-12) == 5.0
        @test next_step(1.0, 1e12) == 0.2
        @test next_step(1.0, 1.0) ≈ 0.9
    end
    @testset "hermite! is exact for a cubic" begin
        p(t) = t^3 - 2t + 1; dp(t) = 3t^2 - 2
        out = [0.0]
        hermite!(out, 0.0, [p(0.0)], [dp(0.0)], 2.0, [p(2.0)], [dp(2.0)], 1.3)
        @test out[1] ≈ p(1.3)
    end
    @testset "resize! changes the dimension" begin
        w = RKF45(1); resize!(w, 3)
        @test length(w.ynew) == 3
    end
end
```

- [ ] **Step 3: Run to see them fail**

Run: `julia --project=. -e 'using Pkg; Pkg.test()'`
Expected: errors that `RKF45` is not defined.

- [ ] **Step 4: Implement `src/Integrator.jl`**

Fehlberg's tableau (propagate the 5th-order solution):

```
c  = 0, 1/4, 3/8, 12/13, 1, 1/2
a2 = 1/4
a3 = 3/32, 9/32
a4 = 1932/2197, -7200/2197, 7296/2197
a5 = 439/216, -8, 3680/513, -845/4104
a6 = -8/27, 2, -3544/2565, 1859/4104, -11/40
b4 = 25/216, 0, 1408/2565, 2197/4104, -1/5, 0
b5 = 16/135, 0, 6656/12825, 28561/56430, -9/50, 2/55
```

No allocation per step: the six stage vectors, `ytmp`, `ynew`, `f0` live in `RKF45`.

- [ ] **Step 5: Run the tests**

Run: `julia --project=. -e 'using Pkg; Pkg.test()'`
Expected: all pass, including the 982 existing tests.

- [ ] **Step 6: Commit** — `git add src/Integrator.jl src/EventLoom.jl test/continuous.jl test/runtests.jl`, message "Add a Runge–Kutta–Fehlberg 4(5) integrator".

### Task 2: Continuous variables and their simulation state

**Files:**
- Create: `src/Continuous.jl` (include after `Variable.jl`)
- Modify: `src/Variable.jl` (fields and constructors, `setproperty!` for `:dt`), `src/Simulation.jl` (one field)
- Test: `test/continuous.jl`

**Interfaces:**
- Consumes: `RKF45` from Task 1.
- Produces:
  - `Variable` gains `index::Int` (0 when not integrated) and `owner::Any` (the `Process` for a continuous variable, else `nothing`). `iscontinuous(v) = !isnothing(getfield(v, :owner))` (internal).
  - Constructors accept `continuous::Bool = false`. `Variable(x; continuous = true)` gives `Variable{Float64}`; `Variable{T}(x; continuous = true)` with `T !== Float64`, or with `data !== :accumulate`, throws `ArgumentError`. Outside a process it throws `ArgumentError` mentioning "process".
  - `Simulation` gains `continuous::Union{Nothing, ContinuousState}` (initially `nothing`). Since `Simulation.jl` is included before `Continuous.jl`, declare the field `continuous::Any` with a comment, as `resources` does.
  - `mutable struct ContinuousState` in `Continuous.jl`: `active::Vector{Integration}` (in the order they started), `owned::IdDict{Process, Vector{Variable{Float64}}}`, `vars::Vector{Variable{Float64}}` (the state vector's variables, in index order), `y`, `dydt`, `w::RKF45`, `h::Float64` (current step size), `step::Union{Nothing, Float64}`, `max_step::Float64`, `evaluating::Bool`. `_continuous(sim) -> ContinuousState` creates it on first use.
  - `struct Integration`: `process::Process`, `derivative::Function`, `condition::Union{Nothing, Function}`.
  - `v.dt = x`: when `cs.evaluating` and `v.index > 0`, sets `cs.dydt[v.index] = Float64(x)`; otherwise throws `ArgumentError` saying dt can only be set in the body of `@work_continuously`. Reading `v.dt` throws `ArgumentError`.

- [ ] **Step 1: Write the failing tests** in `@testset "Continuous variables"`:
  - `v = Variable(150; continuous = true)` inside a process gives `v isa Variable{Float64}` and `v[] == 150.0`; the process's simulation has `v` in `owned[process]`.
  - `Variable(1.0; continuous = true)` at top level and in an `@event` throws `ArgumentError` with "process" in the message.
  - `Variable{Int}(1; continuous = true)` and `Variable(1.0; continuous = true, data = :tally)` in a process throw `ArgumentError`.
  - `v.dt = 1.0` in a process outside `@work_continuously` throws `ArgumentError` mentioning `@work_continuously`; `v.dt` (read) throws `ArgumentError`.
  - An ordinary `Variable(1)` still works as before, and `Simulation().continuous === nothing`.

- [ ] **Step 2: Run to see them fail** — `Pkg.test()`; expected: the new tests fail or error.

- [ ] **Step 3: Implement** the fields, constructors, `ContinuousState`, `Integration`, `_continuous`, and `:dt` handling as above. Every existing `new(...)` in `Variable` gets `0, nothing` for the new fields.

- [ ] **Step 4: Run the tests** — all pass.

- [ ] **Step 5: Commit** — "Add continuous variables".

### Task 3: Working continuously, between events

**Files:**
- Modify: `src/Continuous.jl`, `src/Control.jl` (`_run!`), `src/EventLoom.jl` (export `@work_continuously`, `integration!`)
- Test: `test/continuous.jl`

**Interfaces:**
- Consumes: Task 1, Task 2.
- Produces:
  - `@work_continuously until cond begin body end` and `@work_continuously begin body end`: expands to `_work_continuously(() -> (body; nothing), () -> cond)` (or `nothing` for the condition). Bad forms (a word other than `until`, a missing body) throw `ArgumentError` at expansion.
  - `_work_continuously(derivative, condition)`: needs a process (`_own_process("@work_continuously")`); returns at once if `condition()` is true; otherwise pushes an `Integration`, sets state `:working` and `_pause!`s. In this task it is only woken when its condition holds, and then returns; Task 5 adds waking after `resume`.
  - When a process ends, `_process_ended!` deletes its entry from `owned` (if the continuous state exists), so a long run doesn't keep the variables of every ingot that has left.
  - `integration!(; step = nothing, max_step = Inf, abstol = 1e-6, reltol = 0.0, initial_step = 1e-6)`: sets the current simulation's settings; `ArgumentError` for non-positive `step`, `max_step`, `initial_step` or negative tolerances.
  - `_advance!(sim, t_end::Float64) -> Nothing`: integrates from `sim.time` toward `t_end`. Rebuilds the state vector from the active processes' owned variables (reading their current values, which is how a sudden change is noticed) at every call. Steps are shortened to land on `t_end`. After each accepted step: `sim.time = t`, each variable set with `v.value = y[i]` (recorded), then conditions checked with variables at the step's end; if any holds, those processes leave `active` (their variables get `index = 0`), are scheduled with `schedule_now` in start order, and `_advance!` returns.
  - Derivative evaluation `f!(dydt, t, y)`: writes `y` into the variables' value fields with `setfield!`, sets `sim.time = t`, zeros `dydt`, sets `cs.evaluating = true`, calls each derivative in `active` order, then restores `evaluating`, and afterwards (in `_advance!`) the accepted values and time.
  - In `_run!`: when the continuous state exists and `active` is non-empty, the now list is empty and nothing waiting starts, set `t_end = min(_next_time(future), until)`; if `t_end > sim.time` call `_advance!(sim, t_end)` and `continue`; if `t_end == Inf` and no active integration has a condition, end the run (break) as when nothing is left.

- [ ] **Step 1: Write the failing tests** in `@testset "Working continuously"`, each in its own `@simulation`, with processes defined at the top of `test/continuous.jl`:
  - `cooling(k)`: `v = Variable(1.0; continuous = true)`; `@work_continuously until v[] <= 0.5 begin v.dt = -k * v[] end`; records `current_time()` and `v[]`. With k = 1: stops after `log(2)` within one step's overshoot (use `max_step = 0.01`, so the time is within `0.01` of `log(2)` and `v[] <= 0.5`). Task 4 tightens this.
  - Values at event times: a process decaying with no condition, and events at 1.0, 2.5, 4.0 that record `v[]`; each ≈ `exp(-t)` within `1e-6`.
  - Fixed steps: `integration!(step = 0.1)`; a decay run to `until = 1.0` takes exactly 10 steps (count derivative-body calls: 6 per step, so 60) and `v[] ≈ exp(-1)` within `1e-6`.
  - `max_step`: with `integration!(max_step = 0.05)`, a decay with no condition run to `until = 1.0` makes at least 20 steps: at least 120 derivative-body calls (count them in the body).
  - Coupled: two processes, `x' = y` and `y' = -x` in different processes reading each other's variables; at `t = π`, `x ≈ -1` within `1e-5` (Review Focus 1: afterwards, an event reading the stopped process's variable gets its last value).
  - A process started by an event at `t = 2.0` while another integrates from 0: its variable starts integrating at 2.0 (Review Focus 3).
  - A condition already true: the process returns at once, `current_time() == 0.0`, and no derivative call happens (Review Focus 5).
  - No condition and no events: `start_simulation()` returns, `current_time()` stays where integration began, and `waiting_processes()` lists the process.
  - Ended processes are forgotten: after three ingot-like processes have each finished working continuously and ended, `isempty(sim.continuous.owned)`.
  - Statistics: `v` decaying from 1 over [0, 5] with `max_step = 0.001`: `EventLoom.mean(v.stats) ≈ (1 - exp(-5))/5` within `1e-2`.
  - `integration!(step = 0)` and `integration!(abstol = -1)` throw `ArgumentError`.

- [ ] **Step 2: Run to see them fail** — `Pkg.test()`.

- [ ] **Step 3: Implement** `@work_continuously`, `_work_continuously`, `integration!`, `_advance!`, the derivative evaluation and the `_run!` change, as in the Interfaces. Discrete-only runs must take the existing path: the `_run!` check is `!isnothing(sim.continuous) && !isempty(sim.continuous.active)`.

- [ ] **Step 4: Run the tests** — all pass.

- [ ] **Step 5: Commit** — "Let processes work continuously between events".

### Task 4: Exact crossings

**Files:** Modify `src/Continuous.jl`; Test `test/continuous.jl`.

**Interfaces:**
- Consumes: `hermite!` (Task 1), `_advance!` (Task 3).
- Produces: `_advance!` now refines a crossing found at the end of an accepted step from `t0` to `t1`:
  1. Bisect on `[t0, t1]`: at each trial `t`, set the variables' value fields to `hermite!` of `(y0, f0)` and `(y1, f1)` (raw, with `sim.time = t`), and evaluate every condition; stop when the bracket is shorter than `tol = max(1e-10 * (t1 - t0), 1e-12)`. `tb` is the bracket's upper end.
  2. Redo one step from `(t0, y0)` with `h = tb - t0`, accepted whatever its error.
  3. Check conditions on that state. Processes whose condition holds leave, as in Task 3. If none holds, carry on integrating from `tb` with `h = max(h, tol)`.
  `f1` is the derivative at the step's end: one extra derivative evaluation, made only when a condition holds, so steps with no crossing still cost six evaluations.

- [ ] **Step 1: Write the failing tests** in `@testset "Crossings"`:
  - The ingot formula: `T' = (Tf - T) k` from `T0 = 150`, `Tf = 1500`, `k = 0.12`, until `T >= 900`: stop time ≈ `log((1500 - 150)/(1500 - 900))/0.12` within `1e-6`, with default settings, and `T[] >= 900` (always true, by the rule).
  - The same with `integration!(step = 0.5)` (fixed): within `1e-4` and `T[] >= 900`.
  - Two ingots with different targets, started together: each stops at its own exact time, in time order.
  - Two crossings in the same step at the same time (identical processes): both resume at that time, in the order they started.
  - An event scheduled at exactly the crossing time: both run at that time; `current_time()` never decreases (record times in a vector and check `issorted`) (Review Focus 2).
  - The cooling test from Task 3 tightened: stop time ≈ `log(2)` within `1e-6` with default settings.

- [ ] **Step 2: Run to see them fail** — the exact-time tests fail with the Task 3 behavior.

- [ ] **Step 3: Implement** the refinement.

- [ ] **Step 4: Run the tests** — all pass, including Task 3's.

- [ ] **Step 5: Commit** — "Find the exact time a continuous condition becomes true".

### Task 5: Process control, runs and errors

**Files:** Modify `src/Continuous.jl`, `src/Control.jl` (`interrupt`, `_check_schedulable`, `_stop_waiting!`), `src/Process.jl` (`@process` catch); Test `test/continuous.jl`.

**Interfaces:**
- Consumes: Tasks 2–4.
- Produces:
  - `_integrating(sim, process) -> Bool`: false at once when `sim.continuous === nothing`.
  - `_leave_continuous!(sim, process)`: removes it from `active`, resets its variables' `index`.
  - `interrupt(p)` for an integrating process: leaves the set, notice `time = 0.0`, state `:interrupted`. `_work_continuously` on waking with a false condition registers again and pauses again.
  - `_check_schedulable` throws `ArgumentError("$process is working continuously, so it can't be scheduled")` for an integrating process.
  - `_stop_waiting!` (used by `cancel`) calls `_leave_continuous!` for an integrating process.
  - `struct _ContinuousFailure <: Exception; exception; backtrace; end`: when a derivative or condition throws, `_advance!` catches it, the process leaves the set, the failure is stored for that process in a new `ContinuousState` field, `failures::IdDict{Process, _ContinuousFailure}`, and the process is scheduled immediately; `_work_continuously` on waking throws the stored `_ContinuousFailure`; the `@process` catch calls `_failed!(e.exception, e.backtrace)` for it, so the `ProcessError` holds the original exception and backtrace.

- [ ] **Step 1: Write the failing tests** in `@testset "Control of continuous processes"`:
  - `cancel` at `t = 1.0` of an ingot working continuously inside `@with_resource pits`: the resource's units are back (`pits.available[] == pits.units`), the process is `:terminated`, and integration of others carries on.
  - `interrupt` at 1.0 and `resume` at 3.0: the variable keeps its value over [1, 3] and the process then carries on to its exact crossing, at `(crossing time without interruption) + 2.0` within `1e-6`.
  - `@schedule now p` of an integrating process throws `ArgumentError` mentioning "continuously".
  - `start_simulation(until = 1.0)` then `start_simulation()`: `v[]` at 1.0 ≈ `exp(-1)` within `1e-6`, and the final crossing time equals that of an uninterrupted run within `1e-6` (Review Focus 4).
  - `stop_simulation()` from an event at 2.0, then `start_simulation()`: the same.
  - A sudden change: an event at 1.0 sets `v[] = 1.0`; afterwards `v` follows `exp(-(t - 1))`.
  - Nested simulations: a continuous process inside an inner `@simulation` within an outer one integrates correctly, and the outer simulation's `continuous` stays `nothing`.
  - Errors: a derivative body that throws `DomainError` at `t > 1`: `start_simulation` throws (wrapped as `@simulation` does) a `ProcessError` whose `exception isa DomainError`, and a `finally` block in the process ran.

- [ ] **Step 2: Run to see them fail.**
- [ ] **Step 3: Implement** as in the Interfaces.
- [ ] **Step 4: Run the tests** — all pass.
- [ ] **Step 5: Commit** — "Interrupt, resume, cancel and errors for continuous processes".

### Task 6: The ingot furnace example

**Files:** Create `examples/Ingot-Furnace-Model.jl`; Modify `docs/src/examples.md` (a row in the table).

**Interfaces:** Consumes the public API from Tasks 2–5: `Variable(x; continuous = true, history = …)`, `v.dt = …`, `@work_continuously until … begin … end`.

- [ ] **Step 1: Write the example**, with the header comment layout of `examples/Process-Based-Bank-Model.jl` (title, parameter table, processes, results, running it). Model, from the spec's "The furnace example": `N_PITS = 7`, `FURNACE_TEMP = 1500.0`, `END_TIME = 720.0`, `MEAN_INTERARRIVAL_TIME = 1.5`, initial `Uniform(100, 200)`, heat coefficient `0.07 + Normal(0.05, 0.01)`, final `Uniform(800, 1000)`, `SEED = 42`. A `scheduler` process starts ingots for ever; an event at `END_TIME` prints the report and calls `stop_simulation()`. Every 100th ingot (`i % 100 == 0`) makes its temperature with `history = true` and plots it. Report: total ingots, and stats of wait time, heat time and leaving temperature (tallied `Variable{Float64}`s), and of the number in the furnace (a time-weighted `Variable{Int}` incremented and decremented around `@work_continuously`), with plots of the leaving temperatures and the number in the furnace.

- [ ] **Step 2: Run it** as CI does:

Run (from the repository root, in a temporary environment with `dev .`, Distributions and Plots): `julia --project=<that env> examples/Ingot-Furnace-Model.jl`
Expected: it ends at 720 hours; the minimum leaving temperature is ≥ 800; the mean heat time is about `mean(log((1500 - T0)/(1500 - Tf))/k)` over the distributions (roughly 9 to 11 hours); no errors.

- [ ] **Step 3: Add the row** to the table in `docs/src/examples.md`: "Ingot heating in a furnace with seven pits: each ingot heats continuously, by a differential equation, until it reaches its final temperature (see [Continuous models](manual/continuous.md)). Ported from the Racket Simulation Collection."

- [ ] **Step 4: Commit** — "Add the ingot furnace example".

### Task 7: Documentation, changelog and speed check

**Files:**
- Create: `docs/src/manual/continuous.md`
- Modify: `docs/make.jl` (page "Continuous models" after "Statistics and plotting"), `docs/src/api.md` (a "Continuous models" section with `@docs` for `@work_continuously` and `integration!`), `src/EventLoom.jl` (module docstring line 26), `docs/src/background.md` (line 372), `README.md` (if it says continuous isn't supported), `CHANGELOG.md` (new `## [Unreleased]` section above 0.1.0)

- [ ] **Step 1: Write `docs/src/manual/continuous.md`**: what working continuously means; a cooling example as an `@example continuous` block that runs; `Variable(x; continuous = true)` and ownership; `v.dt`; `until` and exact crossings; integration settings with Racket's defaults; what the body may and may not do; interrupt, resume, cancel; statistics recorded per step. Docstrings for `@work_continuously` and `integration!` cover the same in brief.

- [ ] **Step 2: Update** the "doesn't support continuous models" and "Continuous and hybrid simulation are not supported yet" sentences to say EventLoom supports continuous models in processes, linking the new page. CHANGELOG: "Continuous simulation: `Variable(x; continuous = true)`, `@work_continuously` and `integration!`, and the ingot furnace example."

- [ ] **Step 3: Build the docs**

Run: `julia --project=docs docs/make.jl`
Expected: no errors, no missing-docstring warnings for exports; `docs/build/manual/continuous/index.html` exists and its example output is present.

- [ ] **Step 4: Speed check**

Run: `julia --project=. benchmark/event_list.jl` and `julia --project=. benchmark/bank_model.jl`
Expected: within run-to-run noise (about ±10%) of Task 1's baseline. If not, find the cost on the discrete path (it should be one `isnothing` check per loop turn) before going on.

- [ ] **Step 5: Run the whole test suite** — `Pkg.test()`, all pass.

- [ ] **Step 6: Commit** — "Document continuous models".
