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

## Activities

```@docs
waiting_activities
```

## Processes

[`current_process`](@ref) and the process store let a process keep its own
data. The [harbor example](examples.md) uses both.

```@docs
current_process
waiting_processes
process_store
process_store!
current_process_store
current_process_store!
wait
```

## Messages

[Messages between processes](manual/processes.md#Messages-between-processes)
shows how to use these macros. They aren't exported because they may still
change.

```@docs
@send
@accept
@select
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
