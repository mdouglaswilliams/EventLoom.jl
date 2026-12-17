# Simplified Simulation System
#
# A complete discrete-event simulation engine in about 100 lines, by
# M. Douglas Williams, to show the methods EventLoom is built on. It doesn't use
# EventLoom: run it with `julia Simple-Simulation.jl`.
#
# The documentation page "How it works" walks through this code. The page holds a
# copy of it, so make any change to both.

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

Random.seed!(1)       # the same random numbers, and so the same output, each run
run_simulation(10)
