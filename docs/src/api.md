# API reference

Everything on this page is exported by `using EventLoom`.

```@meta
CurrentModule = EventLoom
```

## Modeling

```@docs
@event
@activity
@process
@schedule
@simulation
@with_resource
Event
Activity
Process
Simulation
```

## Running a simulation

```@docs
start_simulation
stop_simulation
current_time
current_trace
current_trace!
monitor!
```

## Process control

```@docs
work
hold
suspend
interrupt
resume
cancel
waiting_processes
waiting_activities
```

## Messages between processes

[Messages between processes](manual/messages.md) in the manual shows how to use these.

```@docs
@send
@accept
@select
```

## Resources

```@docs
Resource
request
release
```

## Variables and statistics

```@docs
Variable
Var
ActivityStats
ProcessStats
increment!
decrement!
print_stats
reset_stats!
plot_history
history_data
```

## Continuous models

[Continuous models](manual/continuous.md) in the manual shows how to use these.

```@docs
@work_continuously
integration!
```

## Information

```@docs
greet
```

## Random numbers

```@docs
seed
```
