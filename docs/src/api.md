# API reference

Everything on this page is exported by `using SimEngine`.

```@meta
CurrentModule = SimEngine
```

## Modelling

```@docs
@event
@process
@schedule
@simulation
@with_resource
Event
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
```

## Process control

```@docs
work
hold
suspend
interrupt
resume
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
increment!
decrement!
print_stats
plot_history
```

## Information

```@docs
greet
```

## Random numbers

```@docs
seed
```
