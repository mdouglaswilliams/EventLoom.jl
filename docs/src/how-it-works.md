# How it works

This page is for readers who want to know how a discrete-event simulation engine
works inside. It walks through a complete engine in about 100 lines, written by
M. Douglas Williams to show the methods that EventLoom is built on. The engine
is a simplified ancestor of EventLoom, not EventLoom's own code, and it doesn't
use EventLoom.

The whole file is in the repository as
[examples/Simple-Simulation.jl](https://github.com/mdouglaswilliams/EventLoom.jl/blob/main/examples/Simple-Simulation.jl),
and runs with `julia Simple-Simulation.jl`. The code below is run when this
documentation is built, so the output shown is real.

## Events and the future event list

An event here is a time and a Julia task to run at that time. A task is a piece of
code that can stop part way through and carry on later from where it stopped.
Every process in the model has its own task.

```@example how
# Simplified Simulation System

using Printf
using Random
import Base.schedule

"Specify whether the simulation execution should be traced."
const trace = false

# Event Definition and Scheduling

"""
An event represents the application of procedure to its arguments at some
(simulated) future time.
"""
struct Event
    time::Float64
    task::Task
end

isgreater(x::Event, y::Event) = x.time > y.time
nothing # hide
```

The *future event list* holds the events that haven't happened yet. Here it is an
array kept sorted with the latest event first, so the next event is at the end,
where `pop!` takes it off quickly. `isgreater` is the order it is sorted in.

## The simulation and scheduling

A `Simulation` holds the state of a run: the clock, the event that is running, the
future event list, and the *control task*, the task that runs the main loop. This
engine has one simulation, in a constant.

```@example how
"""
A simulation represents the state of an execution. Specifically, it contains
the current time, current event, future event list, and control task for the
simulation.
"""
mutable struct Simulation
    current_time::Float64
    current_event::Union{Event, Nothing}
    future_event_list::Array{Event, 1}
    control_task::Task
    Simulation() = new(0.0, nothing, [], current_task())
end

"The current active simulation."
const current_simulation = Simulation()
current_time() = current_simulation.current_time
current_event() = current_simulation.current_event
control_task() = current_simulation.control_task
nothing # hide
```

To schedule an event, `event_schedule` finds where it belongs in the sorted list,
with a binary search, and inserts it there. An event goes in front of any with the
same time, so it is taken off after them: events at the same time happen in the
order they were scheduled.

```@example how
"""
    event_schedule(ev::Event, ev_list::Array{Event, 1})

Adds an event to the given event list. This routine keeps the event list in
sorted (descending) order, so the next event is at the end.
"""
function event_schedule(ev::Event, ev_list::Array{Event, 1})
    index = searchsortedfirst(ev_list, ev, lt=isgreater)
    insert!(ev_list, index, ev)
end

"""
    schedule(ev::Event)
    schedule(sim::Simulation, ev::Event)

Schedules the event on the future event list for the specified simulation,
which defaults to the current simulation.
"""
schedule(ev::Event) = schedule(current_simulation, ev)
function schedule(sim::Simulation, ev::Event)
    event_schedule(ev, sim.future_event_list)
end
nothing # hide
```

The `@schedule` macros give the same three forms of scheduling that EventLoom has:
`@schedule now`, `@schedule at` a time, and `@schedule in` a delay from now.

```@example how
macro schedule(sym::Symbol, expr)
    @assert sym == :now
    :( schedule(Event(current_time(), $(esc(expr)))) )
end

macro schedule(sym::Symbol, arg, expr)
    @assert sym == :at || sym == :in
    if sym == :at
        return :( schedule(Event($(esc(arg)), $(esc(expr)))) )
    end
    if sym == :in
        return :( schedule(Event(current_time() + $(esc(arg)), $(esc(expr)))) )
    end
end
nothing # hide
```

## Letting time pass and the main loop

These two functions are the heart of the engine. They pass control back and forth
between the control task and the processes with `yieldto`, which stops the task
that calls it and carries on another, from where that one stopped.

```@example how
# Simulation control routines

"""
    work(delay::Real)

Simulate the delay while work is being done.  Add an event to return to this task
in the future to the event list.
"""
function work(delay::Real)
    @schedule in delay current_task()
    yieldto(current_simulation.control_task)
end

"""
    start_simulation()

This is the main simulation loop.
"""
function start_simulation()
    while !isempty(current_simulation.future_event_list)
        current_simulation.current_event = pop!(current_simulation.future_event_list)
        current_simulation.current_time = current_simulation.current_event.time
        if trace
            @printf("%9.3f: %s\n", current_time(),
                    current_simulation.current_event.task)
        end
        yieldto(current_simulation.current_event.task)
        current_simulation.current_event = nothing
    end
end
nothing # hide
```

A process that calls `work(d)` schedules its own task to carry on `d` time units
from now, and then switches to the control task. The process stops there, in the
middle of its code, and keeps its local variables.

The main loop in `start_simulation` repeats three steps until the future event
list is empty:

1. Take off the next event.
2. Move the clock to its time.
3. Switch to its task.

That task runs until it calls `work` again, or ends, and either way it switches
back to the loop. The clock jumps from one event to the next; nothing happens in
between.

## Processes

`@process` defines a function that creates a process: calling it returns a new
task for the body, which doesn't run until the main loop switches to it.

```@example how
# Process

"""
    @process <signature> begin
        <body>
    end

Defines a simulation process with the specified signature and implemented by the
given body.
"""
macro process(sig, body)
    quote
        $(esc(sig)) =
            @task begin
                try
                    $(esc(body))
                finally
                    yieldto(current_simulation.control_task)
                end
            end
    end
end
nothing # hide
```

The `finally` matters. When a task ends, Julia doesn't switch back to the task that
switched to it with `yieldto`, so the main loop would wait forever. Switching to
the control task at the end, even after an error, lets the loop carry on.
EventLoom's [`@process`](@ref EventLoom.@process) ends the same way.

## A model and its run

The model generates `n` customers, with exponentially distributed times between
them, and each stays for a time that is uniformly distributed between 2 and 10:

```@example how
# Random Distributions

"Returns a random float from a uniform distribution between a and b."
function random_uniform(a::T, b::T)::T where T <: AbstractFloat
    a + rand(T) * (b - a)
end

"Returns a random float from an exponential distribution with mean mu."
function random_exponential(mu::T)::T where T <: AbstractFloat
    -mu * log(rand(T))
end

# Example simulation model

"Process to generate n customers arriving into the system."
@process test_generator(n::Integer) begin
    for i = 1:n
        work(random_exponential(4.0))
        @schedule now customer(i)
    end
end

"The ith customer into the system."
@process customer(i::Integer) begin
    println("$(current_time()): customer $i enters")
    work(random_uniform(2.0, 10.0))
    println("$(current_time()): customer $i leaves")
end

"Run the simulation for n customers."
function run_simulation(n::Integer)
    @schedule at 0.0 test_generator(n)
    start_simulation()
end
nothing # hide
```

Running it for 10 customers prints each one entering and leaving, in time order:

```@example how
Random.seed!(1)       # the same random numbers, and so the same output, each run
run_simulation(10)
```

The generator and the customers take turns on one thread: each runs until it
calls `work`, and the main loop then switches to whichever task is due next.

## From this engine to EventLoom

EventLoom works the same way at heart: [`work`](@ref) schedules the process and
switches to the control task, and [`start_simulation`](@ref) takes the next item
off the future event list and switches to it. Here is what EventLoom does where
this engine keeps things simple:

| This engine | EventLoom |
|:------------|:----------|
| The future event list is an array kept in order, so adding an event takes time proportional to the number scheduled. | It is a binary heap, which takes time proportional to the logarithm of that number. Each entry has an insertion number, so ties still run in the order they were scheduled (see [`EventLoom.EventHeap`](@ref) and [`EventLoom.Notice`](@ref)). |
| Every event is a task. | Only processes have a task. [Events](manual/events.md) and [activities](manual/activities.md) are functions that the main loop calls, which is much cheaper. |
| `@schedule now` puts an event on the same list as the others. | A separate now event list holds what is due at the current time, and `@schedule immediate` puts something at its front. `start_simulation(until = t)` can stop the run at a given time. |
| A process is just a task. | A [`Process`](@ref) keeps its task with a state, such as `:working` or `:suspended`. That allows [`suspend`](@ref), [`interrupt`](@ref), [`resume`](@ref) and [`cancel`](@ref), and stops a process that has ended from being scheduled again. |
| A process can only let time pass. | Processes can also wait for a [`Resource`](@ref) or [a message](manual/messages.md). [Statistics](manual/statistics.md) are collected as the simulation runs. |
| There is one simulation, in a global constant. | Each [`@simulation`](@ref) has its own state, and simulations can be nested. |
| An error in a process is lost without a message, because its `finally` switches to the main loop before the error can be reported. The loop carries on. | An error stops the run and is thrown as a [`EventLoom.ProcessError`](@ref) that names the process. |
