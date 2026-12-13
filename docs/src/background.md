# Background

The study of simulation is multidisciplinary with significant inputs from the following
disciplines:

- Modeling and Simulation (M&S)
- Analysis
- Computer Science
- Mathematics

## Modeling and Simulation

*Modeling and Simulation* (M&S) is the use of models, including simulations, to develop
and analyze data as a basis for decision making. Today, M&S is generally considered a
discipline in its own right — particularly by its practitioners. However, its roots are
multidisciplinary — including Industrial Engineering, Operations Research, Computer
Science, and Mathematics — and it is applicable to essentially any discipline.

Although the terms 'modeling' and 'simulation' are often used as synonyms within
disciplines that apply M&S as a tool, within the discipline of M&S they are treated as
separate concepts.

![Modeling and Simulation discipline](figures/M_and_S.png)

### Modeling

*Modeling* (as a subdiscipline of Modeling and Simulation) is the purposeful abstraction
of a concept or observable phenomenon, typically in order to retain only information that
is relevant for a particular purpose.

A *process* is a set of interdependent and linked tasks that use resources to produce a
given result. These tasks may be performed by people, machines, nature, or any other type
of agent. The resources used may be time, money, energy, material, etc.

A *system* is a set of interdependent parts that form an integrated whole. Systems have:

- _structure_ — defined by its parts and their composition;
- _interconnectivity_ — relationships among its parts; and
- _behavior_ — generally specified by one or more processes.

A *model* is a representation of a referent process or system. The model should be scoped
to the analysis it is to support. Irrelevant details should be ignored, and relevant
details should be abstracted to the appropriate level. A taxonomy of models is shown
below.

![Model taxonomy](figures/model_taxonomy.png)

A *conceptual model* is a model used to describe a system concept for the purposes of
concept exploration and elaboration. No formal representation is required — although such
formal representations, such as the Unified Modeling Language (UML), do exist — and
diagrams, outlines, text, etc. are often used.

It can be argued that any engineering development — including software and business
processes — is a conceptual modeling effort.

A *physical model* is a physical representation of a referent system that can be used to
analyze physical aspects of a system.

A *mathematical model* is a mathematical representation of a referent process or system.

A *computational model* is a representation of a referent process or system expressed as a
computer program.

### Simulation

*Simulation* (as a subdiscipline of Modeling and Simulation) is the application of a model
over time and possibly space.

A *simulation* is a computational model that abstracts time, and possibly space, in some
specific manner.

![Simulation](figures/simulation.png)

Other types of models support the development of simulations by supplying concepts, data,
and equations.

![Model types](figures/model_types.png)

A taxonomy of simulations based on the method of time abstraction is shown below.

![Simulation taxonomy](figures/simulation_taxonomy.png)

A *(fixed) time step* simulation advances time by either fixed or varying time steps and
executes the complete model at each time step. The model is specified in terms of time or
delta time (from the previous time). This is the simplest time abstraction and is often
used for simple games or visualizations where graphical aesthetics are more important than
analytical results.

A *discrete-event simulation* advances time in arbitrary time steps and only executes the
event(s) scheduled for that time. This is the type of simulation most often used for
process or system analysis. One or more event lists maintain a list of the events
scheduled to be executed.

A *continuous simulation* advances time using some numerical integration technique. The
model itself is specified as a set of differential equations.

A *hybrid simulation* combines discrete-event and continuous simulations.

A taxonomy of simulations based on mathematical abstractions:

- _deterministic_ — produces the same results for each set of inputs;
- _stochastic_ — produces varying, but statistically relevant, results based on the
  statistical distributions of the inputs; and
- _chaotic_ — produces (possibly widely) varying results for each set of inputs.

We are primarily interested in stochastic simulations.

A taxonomy based on level of detail or fidelity:

- _analytic_ — a high-level (generally deterministic) model of the first-order effects
  of a system
- _dynamic_ — models all relevant effects for the required analysis of a system
  - _stochastic_ — multiple Monte Carlo runs to produce statistically relevant results
  - _parametric sweep_ — steps through model parameters to determine range of results
- _emulative_ — models down to the fundamental components of a system

### Analysis

*Analysis* generically refers to any method for data analysis.

*Data Analysis* (or analysis of data) is the process of inspecting, cleaning,
transforming, and modeling data with the goal of highlighting useful information,
suggesting conclusions, and supporting decision making. Data Analysis has multiple facets
and approaches, encompassing diverse techniques under a variety of names in different
business, science, and social science domains.

Some specific areas of analysis that are of interest to us include:

- Design of Experiments
- Simulation Requirements
- Parametric Analysis
- Statistical Analysis
  - Monte Carlo Analysis
- Resource Analysis
  - Open Loop
  - Closed Loop

An *experiment* is the process of making an observation.

A *sample space* is a set of possible outcomes for an experiment.

A *sample* is the outcome of an experiment.

### Computer Science

Our primary focus is on how we — as computer scientists — can support the Modeling and
Simulation and Analysis domains in the use of simulations for decision making.

![Computer Science taxonomy](figures/CS_taxonomy.png)

We won't specifically define these subdisciplines of Computer Science. We assume readers
are familiar with programming, algorithms and data structures, and programming
languages. A knowledge of Artificial Intelligence is not needed.

Programming is important because simulations are computational models that are expressed
as computer programs. Some very specific programming techniques — for example,
co-routines — are important for certain aspects of developing simulations.

Some specific algorithms and data structures are essential for efficient execution of
simulations. For example, there are several alternative data structures that can be used
to maintain event lists in discrete-event simulations — e.g., lists, skip lists, or
priority queues.

Programming languages not only give us specific programming languages — like the one
used here, Julia — but also give us the concept of domain-specific languages. A
domain-specific language (DSL) is a type of programming language or specification language
in software development and domain engineering dedicated to a particular problem domain,
a particular problem representation technique, and/or a particular solution technique.
In our case, the problem domain is the development and the analysis of results of
simulations.

### Mathematics

Mathematics underlies all of the above disciplines to some extent.

## Discrete-Event Simulation

A *discrete-event simulation* advances time in arbitrary time steps and only executes the
event(s) scheduled for that time. This is the type of simulation most often used for
process or system analysis. One or more event lists maintain a list of the events
scheduled to be executed.

A discrete-event simulation is generally more efficient than a (fixed) time step
simulation for two reasons:

1. the control mechanism can skip (potentially large chunks of) simulated time between
   events, and
2. only the code for the event(s) scheduled at the simulated time is executed — as
   opposed to the whole model.

Finally, a (fixed) time step simulation can easily be developed and executed using a
discrete-event simulation control strategy.

### Example: a bank with two tellers and a single queue

The following is a queuing model of a (simplified) bank with two tellers and a single
queue. Customers arriving first enter the queue. When a teller is idle, they call the
customer at the head of the queue, who exits the queue and is served by the teller. The
customer exits when they finish their transaction.

![Two teller bank model](figures/bank_model.png)

Consider an observation of this system for a brief period of time with seven customers.

![Time line of customers](figures/timeline.png)

We will consider the period covered by this observation as 16 minutes (9:01 through 9:17).
[This isn't the only possible observation period. For example, one could have considered
it as having started 9:00.]

There are a number of quantitative measures or metrics we can compute from this data.

#### Mean interarrival time and mean arrival rate

The mean interarrival time is the time between the arrival of the first customer and the
last customer divided by the number of customers minus one. [We subtract one because we
are measuring the time between the arrivals.] In our case, the time between the arrival of
the first customer and the last customer is 9:10 – 9:01 = 9 minutes, divided by
(7 – 1) = 6. This gives us a mean interarrival time of 1.5 minutes / customer. The mean
arrival rate is the reciprocal of the mean interarrival time and is 0.67
customers / minute.

#### Average queue length

The average queue length is the accumulated queue length divided by the total time. To
compute the accumulated queue length, we note the queue lengths over time.

![Plot of queue length](figures/queue_length.png)

The accumulated queue length is computed by summing the queue length over time.

```text
9:01 – 9:04 = 0 people × 3 minutes = 0 people minutes
9:04 – 9:05 = 1 person × 1 minute  = 1 person minute
9:05 – 9:06 = 2 people × 1 minute  = 2 people minutes
9:06 – 9:08 = 1 person × 2 minutes = 2 people minutes
9:08 – 9:10 = 2 people × 2 minutes = 4 people minutes
9:10 – 9:11 = 3 people × 1 minute  = 3 people minutes
9:11 – 9:14 = 2 people × 3 minutes = 6 people minutes
9:14 – 9:15 = 1 person × 1 minute  = 1 person minute
9:15 – 9:17 = 0 people × 2 minutes = 0 people minutes
```

So, the average queue length = accumulated queue length / total time = 19 people minutes
/ 16 minutes = 1.19 people.

#### Average wait time

The average customer wait time is the total customer wait time divided by the number of
customers. The lengths of the dashed lines in the time line are the individual customer
wait times. The total customer wait time is 0 + 0 + 2 + 2 + 4 + 6 + 5 = 19 minutes.
Therefore, the average customer wait time is 19 / 7 = 2.71 minutes.

#### Teller utilization

The teller utilization for each teller is the time the teller is busy with a customer
divided by the total time and is generally expressed as a percentage. The utilization for
teller 1 is 16 minutes / 16 minutes = 100% since teller 1 is busy for the entire
observation period. The utilization for teller 2 is 13 minutes / 16 minutes = 81%.

The total teller utilization is (16 minutes + 13 minutes) / (2 × 16 minutes) = 90.6%.

#### The events

As stated earlier, a discrete-event simulation advances time in arbitrary time steps and
only executes the event(s) scheduled for that time. In the example above, the times at
which events are executed and the specific events involved are:

```text
9:01  Arrive(C1), Service(T1, C1)
9:02  Arrive(C2), Service(T2, C2)
9:04  Arrive(C3)
9:05  Arrive(C4)
9:06  Depart(C2), Service(T2, C3)
9:07  Arrive(C5), Depart(C1), Service(T1, C4)
9:08  Arrive(C6)
9:10  Arrive(C7)
9:11  Depart(C3), Service(T2, C5)
9:14  Depart(C5), Service(T2, C6)
9:15  Depart(C4), Depart(C6), Service(T1, C7)
9:17  Depart(C7)
```

### Approaches to discrete-event simulation

The following is a taxonomy of discrete-event simulations.

![Discrete event simulation taxonomy](figures/discrete_event_taxonomy.png)

#### Event-based approach

An *event* is an occurrence that signals a change in the state of the system. These are
the shapes in the time line above. Specifically, there are three different event classes
depicted:

1. customer arrivals as squares,
2. teller services customer as triangles, and
3. customer departures as circles.

An event-based approach consists of a collection of event classes. Each event class models
a state change and is responsible for scheduling subsequent, dependent events.

An event instance is a unique occurrence of an event at a specified time and with specific
arguments.

**Pros:** most easily implemented (as a control strategy), can be implemented in any
modern programming language, very flexible.

**Cons:** can be more difficult to program the simulation.

#### Activity-based approach

An *activity* is some (potentially) time-consuming action performed by the process or
system. These are the individual line segments in the time line above. There are two
different activity classes depicted:

1. the time (possibly zero) spent in the queue, and
2. the service time for the teller to process the customer's transaction.

An activity can be represented as a starting event, a duration, and an ending event. The
duration is typically a stochastic function.

An activity-based approach can also be implemented as an activity network where the nodes
are the activities and the links are subsequent activities. This is very useful for
simulation of manufacturing processes.

**Pros:** lends itself to a networked structure.

**Cons:** can be less efficient since there may be more primitive events — because we may
need to split a single event across two activities (end one and start the next).

#### Process-based approach

A *process* models the life cycle of a process or system. These are the complete lines —
arrival through departure — in the time line above. There is only one process depicted:
the customer process. [Typically the teller is modeled as a resource.]

**Pros:** basically the easiest to program — from a simulation perspective, can subsume
event-based or activity-based approaches.

**Cons:** requires more advanced language structures (e.g., co-routines or tasks), which
may be inefficient.

## Where EventLoom fits

EventLoom is a discrete-event simulation engine, and its macros form a small
domain-specific language embedded in Julia. The terms above map onto it like this:

| Concept | In EventLoom |
|:--------|:-------------|
| Event list | The simulation's list of scheduled events and processes, filled with [`@schedule`](@ref) and run in time order by [`start_simulation`](@ref) |
| Event | A function defined with [`@event`](@ref), which happens at an instant |
| Activity | A function defined with [`@activity`](@ref), with a start, a duration and a stop |
| Process | A function defined with [`@process`](@ref), written as sequential code that runs over simulated time using [`work`](@ref), [`hold`](@ref) and [`suspend`](@ref). Processes are coroutines (Julia tasks) |
| Resource | A [`Resource`](@ref), which processes [`request`](@ref) and [`release`](@ref), and which records its queue and utilization |
| Statistical analysis | [`Var`](@ref Variable)s and resources collect statistics as the simulation runs; [`print_stats`](@ref) and [`plot_history`](@ref) report them |
| Monte Carlo runs | Repeated runs of a model, each in its own [`@simulation`](@ref) and with its own [`seed`](@ref) (see [Many runs](manual/running.md#Many-runs)) |
| Communication between processes | Messages, sent with [`EventLoom.@send`](@ref) and accepted with [`EventLoom.@accept`](@ref) or [`EventLoom.@select`](@ref) (see [Messages between processes](manual/processes.md#Messages-between-processes)) |

EventLoom supports all three approaches, and models can mix them:

| Approach | In EventLoom | Bank example |
|:---------|:-------------|:-------------|
| Event-based | [`@event`](@ref) defines the event classes; each event schedules the events that follow it | [Event-Based-Bank-Model.jl](https://github.com/mdouglaswilliams/EventLoom.jl/blob/main/examples/Event-Based-Bank-Model.jl) |
| Process-based | [`@process`](@ref) defines the customer's life cycle, and a [`Resource`](@ref) models the tellers | [Process-Based-Bank-Model.jl](https://github.com/mdouglaswilliams/EventLoom.jl/blob/main/examples/Process-Based-Bank-Model.jl) |
| Event- and process-based | Events for the arrivals, processes for the customers | [Mixed-Bank-Model.jl](https://github.com/mdouglaswilliams/EventLoom.jl/blob/main/examples/Mixed-Bank-Model.jl) |
| Activity-based | [`@activity`](@ref) defines the service, which waits with `@when` for a teller, and has the departure as its stop | [Activity-Based-Bank-Model.jl](https://github.com/mdouglaswilliams/EventLoom.jl/blob/main/examples/Activity-Based-Bank-Model.jl) |

An activity starts when it is scheduled, or, with `@when`, once a condition is met, such
as a teller being free (see [Waiting for a condition](manual/activities.md#Waiting-for-a-condition)).
Continuous and hybrid simulation are not supported yet.

### The bank example in EventLoom

Here is the observation above as a process-based model. Time 0 is 9:01, and each
customer arrives and is served for the minutes the time line shows. The two tellers are
a [`Resource`](@ref), which keeps the queue and its statistics:

```@example background
using EventLoom

arrival = [0, 1, 3, 4, 6, 7, 9]      # minutes after 9:01
service = [6, 4, 5, 8, 3, 1, 2]      # minutes with a teller

@process bank_customer(i, tellers) begin
    @with_resource tellers begin     # wait in the queue for a teller
        work(service[i])             # then be served
    end
end

tellers = Resource(2, "tellers")
@simulation begin
    for i in eachindex(arrival)
        @schedule at arrival[i] bank_customer(i, tellers)
    end
    start_simulation()
end

println("Observation period:   ", tellers.queue_length.stats.n, " minutes")
println("Average queue length: ", round(tellers.queue_length.stats.mean, digits = 2))
println("Average wait:         ", round(tellers.wait.stats.mean, digits = 2), " minutes")
println("Teller utilization:   ",
        round(100 * tellers.allocated.stats.mean / 2, digits = 1), "%")
nothing # hide
```

These are the numbers worked out by hand above. The [bank examples](examples.md) run the
same model with random arrival and service times for 100 customers. Two of them repeat it
10,000 times: the open-loop model finds how many tellers are needed for nobody to wait, and
the closed-loop model finds how long customers wait for two tellers.

## Why Julia

Julia suits EventLoom because a discrete-event engine needs two things that
usually pull against each other: code that is easy to write and read, and a run
loop fast enough for millions of events. Julia gives both. Models read almost
like pseudocode, and the JIT compiler turns them into native code that runs
close to C speed, so you don't end up with a slow scripting front end over a
compiled core. Julia's tasks are lightweight coroutines that can switch
directly with `yieldto`, and they map onto the process-based approach, so each
customer, teller or machine can be written as an ordinary sequential function
that waits and resumes. Macros like `@process` and `@simulation` hide the
scheduling details. The rest of the ecosystem, including plotting, statistics,
random number generation and documentation, works with the engine without glue
code.

- **Speed without a second language:** The run loop, event list and resource
  queues are written in Julia and compiled to native code. You don't need to
  rewrite hot paths in C or C++, and type-stable code keeps dispatch overhead
  low.
- **Coroutines built in:** Julia's tasks let a process suspend in the middle of
  a function and resume later. That's what lets EventLoom offer process-based
  modeling without threads or callback chains.
- **Macros for a modeling language:** [`@event`](@ref), [`@process`](@ref), [`@schedule`](@ref) and
  [`@simulation`](@ref) give EventLoom a compact modeling syntax that still compiles to
  plain Julia, so errors and stack traces point at the user's own code.
- **Multiple dispatch:** Generic functions such as [`request`](@ref), [`release`](@ref) and
  [`plot_history`](@ref) can be extended for new types without changing the engine.
- **Package extensions:** Plots support lives in a separate extension that
  loads only when Plots does, so the core package stays light.
- **Numerical and statistics libraries:** Distributions.jl and the `Random`
  standard library give models good random-variate generation right next to
  the model, as the examples show.
- **Reproducibility:** Seeded random number generators and Julia's package
  manager, with `Project.toml` and `Manifest.toml`, make it easy to rerun a
  model exactly.
- **Interactive work:** The REPL, Pluto and Jupyter let modelers build up a
  model step by step, look at its state and plot results in the same session.
- **Documentation and testing:** Documenter runs the examples in this manual
  when the docs are built, so they're checked against the current code every
  time.

### Origins

EventLoom's module docstring tells where it comes from and why Julia was chosen:

```@docs
EventLoom
```
