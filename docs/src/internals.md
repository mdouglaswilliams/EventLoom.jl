# Internals

These names aren't exported. They are reachable as `EventLoom.name`, but may
change without notice.

```@meta
CurrentModule = EventLoom
```

## Stopping and errors

```@docs
succeed
fail
StopSimulation
ProcessError
```

## Processes

[`current_process`](@ref) and the process store let a process keep its own
data. The [harbor example](examples.md) uses both.

```@docs
current_process
process_store
process_store!
current_process_store
current_process_store!
wait
```

## Queues

The queues aren't exported, because their names clash with DataStructures.jl.
Each keeps its length in a [`Var`](@ref Variable), `q.n`, for statistics.

```@docs
Queue
LifoQueue
PriorityQueue
enqueue!
dequeue!
add!
remove!
```

## The event lists

A simulation has two lists. Things scheduled `now` or `immediate` go on the now
event list, which runs first. Everything else goes on the future event list, a
binary heap ordered by time.

```@docs
Notice
EventHeap
CallName
simulation
current_simulation
```


## Continuous simulation

A simulation that has processes working continuously keeps a
[`ContinuousState`](@ref): each process's [`Integration`](@ref), and a state
vector of all their continuous variables, rebuilt by [`_rebuild!`](@ref) when a
process starts or stops working continuously. Between events, [`_advance!`](@ref)
integrates the state vector with [`RKF45`](@ref) steps. After each accepted
step, it records the variables' values at the middle of the step, calls the
monitor, and checks the conditions; when one has become true, [`_crossing`](@ref)
finds the time within the step by bisection on a [`hermite!`](@ref)
interpolation, the step is redone to that time, and
[`_wake_finished!`](@ref) schedules the processes whose conditions hold to
continue. While the integrator tries steps, the clock and the variables hold
trial values, and nothing is recorded. An exception from a derivative body or a
condition is kept as a [`_ContinuousFailure`](@ref) and thrown in its process.

```@docs
ContinuousState
Integration
RKF45
rkf45_step!
next_step
hermite!
_rebuild!
_advance!
_crossing
_wake_finished!
_ContinuousFailure
_monitor!
```
\n