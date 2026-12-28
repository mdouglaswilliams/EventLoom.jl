# Continuous simulation in EventLoom: design

Status: draft for review, 2026-12-27. Branch: `dynamic-simulation`.

## Intent

EventLoom reimplements the discrete-event part of the Racket Simulation
Collection, and says it "doesn't support continuous models" (`src/EventLoom.jl`,
`docs/src/background.md`). The Racket collection was a combined discrete and
continuous engine: a process could *work continuously*, with variables that
change by differential equations between discrete events, until a condition
became true.

M. Douglas Williams wants that part brought to EventLoom so that the Racket
continuous examples can be ported, **starting with the ingot furnace**
(`examples/model-2.rkt` in the Racket collection). Success is the furnace model
running in EventLoom, written much as it was in Racket, with results that agree
with what the model predicts, followed by ports of the other continuous examples.

## Goals

- A process can work continuously: its continuous variables change according to
  derivatives it gives, while other events and processes run, until a condition
  it gives becomes true (or for ever, if it gives none).
- Many processes can work continuously at once, and their equations can read
  each other's variables (model-3: ingots heat toward a furnace temperature that
  is itself continuous). They are integrated together, as one system, whose size
  changes as processes start and stop working continuously.
- Discrete events keep their exact times: integration stops at each one.
- The time a condition becomes true is found accurately, not just to the next
  integration step.
- Fixed-step integration (Racket's model-2a) and adaptive integration with a
  maximum step (model-2b) are both available.
- Continuous variables are ordinary EventLoom variables otherwise: their
  statistics and histories work, and can be plotted.

## Non-goals (for now)

- Monitors called at each integration step, and animation. The Racket
  `interactions` example needs them; they come with that port, later.
- Other integration methods, stiff solvers, or DifferentialEquations.jl. Approach
  3 below leaves room for them later, but nothing is built for it now.
- Matching Racket's numbers exactly. The random number streams differ, and
  EventLoom finds condition crossings exactly where Racket stopped at the first
  step past them.
- Continuous variables of types other than `Float64`, and vector-valued
  variables.

## Anti-goals

- Slowing down discrete-only models. A model with no continuous variables must
  run as fast as it does now (`benchmark/event_list.jl` and
  `benchmark/bank_model.jl` are the check).
- A heavy dependency. EventLoom's dependencies stay as they are.
- Changing what any existing model does.

## Constraints

- Julia 1.10 or later, as now.
- Processes are Julia tasks that switch to and from the control task with
  `yieldto`. Integration runs in the control task (`_run!`), not in the
  processes' tasks.
- Nested simulations and repeated `start_simulation` calls (with `until`) must
  keep working: each `Simulation` has its own continuous state.

## Approaches

These were laid out, and **the built-in integrator was chosen by M. Douglas
Williams**:

1. **Built-in integrator (chosen).** A small Runge–Kutta–Fehlberg 4(5)
   integrator in EventLoom, the method the Racket collection used through the
   Science Collection, with fixed or adaptive steps and a maximum step size. No
   new dependencies, easy to resize as processes start and stop, and condition
   crossings can be found exactly. Covers all four Racket continuous examples.
2. **DifferentialEquations.jl (OrdinaryDiffEq) as a package extension.** Many
   solvers and well-tested event detection, but a heavy dependency, and the
   problem would be rebuilt every time the set of variables changes, which
   happens at every ingot's arrival and departure. More complex for no gain in
   these examples.
3. **The built-in integrator behind a solver interface.** Approach 1 now, with an
   interface for plugging in other solvers later. Slightly more design up front.

## The model's view (the API)

The furnace, in EventLoom:

```julia
@process ingot(i) begin
    temp = Variable(initial_temp; continuous = true)
    arrived = current_time()
    @with_resource pits begin
        wait_time[] = current_time() - arrived
        start = current_time()
        @work_continuously until temp[] >= final_temp begin
            temp.dt = (FURNACE_TEMP - temp[]) * heat_coeff
        end
        heat_time[] = current_time() - start
        leave_temp[] = temp[]
    end
end
```

Each item below is **my call** (Claude's), made to follow the Racket design
unless noted:

- **Continuous variables:** `Variable(x; continuous = true)` makes a
  `Variable{Float64}` (the value is converted) whose value the integrator
  changes. The other keywords (`history`, `stats`) work as now; `data` must be
  `:accumulate`, the default, and anything else is an `ArgumentError`.
- **Ownership:** as in Racket, a continuous variable belongs to the process that
  creates it, and is integrated while that process works continuously. Creating
  one outside a process is an error. Any code can read its value, including the
  derivatives of other processes.
- **Derivatives:** `v.dt = expr` sets the derivative of `v`, like Racket's
  `set-variable-dt!`. It is allowed only in the body of `@work_continuously`
  while the integrator evaluates it; anywhere else it is an error. A variable
  whose derivative the body doesn't set has derivative 0 for that evaluation.
  `v.dt` can't be read.
- **Working continuously:** `@work_continuously until cond begin body end`, and
  `@work_continuously begin body end` with no condition (model-3's furnace).
  The body runs many times, at trial times and values, and should only compute
  derivatives: it shouldn't schedule anything, wait, or set variables. That is
  documented, not enforced. `cond` is any `Bool` expression; it can read
  variables and `current_time()`.
- **Setting a variable** of a process that is working continuously, from outside
  the integrator (for example from an event: a sudden change), is allowed: the
  integrator restarts from the new value at that time. (Racket allowed it too.)
- **Integration settings,** per simulation, with Racket's defaults:
  `EventLoom.integration!(; step = nothing, max_step = Inf, abstol = 1e-6,
  reltol = 0.0, initial_step = 1e-6)`, called in the `@simulation` body. With
  `step` a number, steps are fixed at that size (model-2a: `step = 1/60`);
  otherwise they are adaptive, kept within the tolerances and at most
  `max_step` (model-2b: `max_step = 1/60`). Exported or not is left to the
  builder; it is exported if the examples need it.
- **States:** a process working continuously has state `:working`, as `work`
  gives. The trace prints it as for `work`.

## How it runs

All **my call**:

- **Continuous set.** Each `Simulation` keeps the processes working
  continuously, in the order they started, each with its derivative function,
  its condition function (or none) and its variables, and a flag that says the
  set changed. Only the processes in the set are integrated. When the set is
  empty, `_run!` does exactly what it does now, which is how discrete-only models
  keep their speed.
- **`@work_continuously`** builds two closures from the body and the condition,
  registers the current process with them, and pauses the process
  (`_pause!`). If the condition is already true it returns at once, without
  integrating. When the process is woken, it returns, unless the condition is
  false (it was resumed after an interrupt), in which case it registers again
  and pauses again.
- **Main loop.** In `_run!`, when nothing is due now and the continuous set is
  not empty, the integrator advances from `sim.time` toward the next discrete
  event time, or `until`, whichever is first, before that event is taken. Steps
  are shortened to land on that time exactly. If no discrete event is pending
  and no process in the set has a condition, the run ends, as it does when
  nothing is left, so a model can't integrate for ever by accident.
- **State vector.** When the set has changed, the integrator rebuilds its state
  vector from the variables' current values, and an index for each variable.
  The step size it had is kept.
- **Evaluating derivatives.** For each evaluation at a trial time and state, the
  integrator writes the trial values straight into the variables' value fields
  (without recording them), sets `sim.time` to the trial time, sets every
  derivative to 0, calls each process's derivative function in turn, and reads
  the derivatives back. Afterwards the variables hold the accepted values again
  and `sim.time` is restored. So derivative code reads variables with `v[]` as
  usual, and reading a variable costs nothing extra in discrete models.
- **Integrator.** Runge–Kutta–Fehlberg 4(5). Adaptive: the error estimate of each
  component is kept within `abstol + reltol * |y|`; a rejected step is retried
  smaller, and the next step grows or shrinks with the usual safety factor (0.9)
  and limits (at most 5 times larger, at least a fifth). Fixed: every step is
  `step`, except where shortened to land on an event time or a crossing. Steps
  are never longer than `max_step`.
- **Accepted steps.** After each accepted step, each variable's value is set the
  ordinary way, at the step's midpoint, so its time-weighted statistics and
  history record it by the trapezoid rule: the old value for the first half of
  the step, the new one for the second. (Changed after review from counting the
  value as constant over each step, as Racket did, which left a mean about 3%
  off with the default steps.)
- **Conditions and crossings.** After each accepted step the conditions are
  checked, with the variables at the step's end. If any is true, the integrator
  finds the earliest time in the step at which one becomes true, by bisection on
  a cubic Hermite interpolation of the state between the step's two ends (values
  and derivatives are known at both), to a time tolerance of about 1e-10 times
  the step, or 1e-12, whichever is larger. It then redoes the step from its start to the
  upper end of the bisection bracket (the first time found where a condition
  holds), so the state there comes from the integrator, not from interpolation.
  If, because of the integration error, no condition holds on that redone state,
  it carries on integrating, and catches the crossing at most a step later; steps
  there have a floor (the crossing tolerance), so they can't shrink for ever.
  A process leaves the set only when its condition is true on the integrator's
  state, so a condition always holds when `@work_continuously` returns: in the
  furnace, `leave_temp >= final_temp` always. Every such process is scheduled
  now, in the order they started working continuously. The others carry on
  after the discrete events at that time have run. Tests of crossing times
  allow for the integration error, not just the bisection tolerance.
- **Errors.** An exception in a derivative or condition is a failure of that
  process: the run stops with a `ProcessError` naming it, as for an error in its
  own code.
- **Process control.**
  - `cancel` takes the process out of the continuous set, and cancels it as
    now, so `finally` and `@with_resource` clean up.
  - `interrupt` takes it out of the set and returns its notice with `time` 0.
    `resume` wakes it, and `@work_continuously` registers it again (see above),
    so it carries on working continuously from its variables' values then.
  - `stop_simulation`, `until` and a later `start_simulation` leave the set as it
    is, so a continued run carries on integrating.
  - `waiting_processes` lists a process that is working continuously with no
    condition when the run ends, as it lists one that is working.
  - `@schedule` of a process that is working continuously is refused, as for a
    process that is already scheduled.
  - An exception in a derivative or condition is thrown in the process where
    it is paused, in `@work_continuously`, so its `finally` blocks and
    `@with_resource` clean up, and the run then stops with a `ProcessError`.
- **Nested simulations.** Each simulation has its own continuous set and
  settings. A continuous variable belongs to the simulation it was created in.

## Deliverables

In the order they would land, each as its own pull request, the first now:

1. **The engine and the furnace.** Everything above; the furnace model
   (Racket's `model-2.rkt`) as `examples/Ingot-Furnace-Model.jl`; a manual page,
   "Continuous models", after the resources and statistics pages; the
   "doesn't support continuous models" statements updated; tests; a CHANGELOG
   entry under "Unreleased".
2. **Fixed and adaptive steps:** the examples model-2a and model-2b, perhaps as
   options of the furnace example rather than separate files. Fixed steps and
   `max_step` themselves are in the engine, in the first pull request.
3. **A continuous furnace:** model-3.
4. **Interactions:** monitors, and the `interactions` example, with animation if
   it fits; designed when it comes up.

## The furnace example

Ported from `model-2.rkt`: 7 pits, a furnace at a constant 1500 degrees, a run of
720 hours, ingots arriving with exponential gaps of mean 1.5 hours, starting at a
temperature uniform on [100, 200], heated with coefficient `0.07 + N(0.05,
0.01)`, until a final temperature uniform on [800, 1000]. It reports wait time,
heat time and leaving temperature statistics, and the number of ingots in the
furnace, and plots the temperature history of every 100th ingot and the
leaving temperatures, as the Racket model did. It uses Distributions and Plots,
as the other examples do, and a fixed seed. EventLoom can't turn on a variable's
history after it is made, as Racket's `accumulate` did, so every 100th ingot
makes its temperature variable with `history = true`.

## Testing

**My call:** test-first, as the rest of EventLoom.

- The integrator against exact solutions: exponential decay and growth, and a
  linear system (harmonic oscillator), adaptive and fixed, within tolerance.
- Crossing times against the exact one: an ingot's temperature
  `T(t) = Tf - (Tf - T0) e^(-k t)` reaches `Tc` at `log((Tf - T0)/(Tf - Tc))/k`.
- Events during integration run at their exact times, with the right values.
- Coupled processes: two variables in two processes whose derivatives read each
  other, against the exact solution.
- Processes starting and stopping working continuously while others continue.
- `cancel`, `interrupt` and `resume`, `stop_simulation`, `until` and continuing,
  nested simulations, and a sudden change set from an event.
- Errors: a derivative that throws (a `ProcessError`), `dt` set outside the body,
  a continuous variable made outside a process, `data = :tally`.
- Statistics: the time-weighted mean of a continuous variable is close to the
  exact mean over time.
- Speed: the two benchmarks show no slowdown for discrete-only models.

## Left to the builder

- Names of internal functions and types, and where the code lives (a new
  `src/Continuous.jl` is suggested).
- Whether `integration!` is exported, as long as the examples can use it.
- The exact step-size controller details and crossing tolerance, within the
  above.
- How the manual page is organized, and its examples.

## Addendum: `@when` during integration (approved 2026-12-27)

The `@when` conditions of waiting activities join the conditions watched while
variables are integrated: after each step they are checked with the processes'
conditions, and the crossing is found the same way. The integration then stops
there and the main loop starts the activity. An error or `stop_simulation` from
such a condition acts as between events. With no events, no `until` time and no
process condition, integration carries on while an activity waits (the user's
choice), so a condition that can't become true runs for ever; the manual says
to give such a model an `until` time. `@select` guards are unchanged.
