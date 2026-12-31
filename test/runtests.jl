using EventLoom
using Test
using Random: MersenneTwister

# Events used by the tests below. These must be defined at top level.
const LOG = String[]

@event arrive(customer, n::Int) begin
    push!(LOG, "arrive $customer $n")
    customer
end

@event tick() begin
    push!(LOG, "tick")
end

@event delayed(x = 1) begin
    x
end

@event batch(first, rest...) begin
    (first, rest)
end

@event priority(x::Int; level = 0, label::String = "none") begin
    (x, level, label)
end

@event opts(x; kws...) begin
    (x, values(kws))
end

# Processes used by the tests below. Creating them doesn't run their bodies.
using EventLoom: @process, Process, @simulation, Simulation

@process customer(name, n::Int) begin
    println("$name x $n")
end
@process idle() begin nothing end
@process withdefault(x::Int = 1) begin x end
@process group(first, rest...) begin rest end
@process prio(x; level = 0, label::String = "none") begin x end
@process popts(x; kws...) begin x end

# Events and processes for the simulation control tests below
using EventLoom: @schedule, start_simulation, work, Notice
const RUN = String[]
note(s) = push!(RUN, "$(EventLoom.current_time()): $s")

@event ping(x) begin note("ping $x") end
@event halt(status) begin
    note("halt")
    stop_simulation(status)
    note("after halt")              # never runs
end
@event pass_event() begin EventLoom.succeed() end
@process quitter(d, status) begin
    work(d)
    note("quitter stops")
    stop_simulation(status)
    note("after stop")              # never runs
end
@process fail_process() begin EventLoom.fail() end
@process worker(name, d) begin
    note("$name starts")
    work(d)
    note("$name done")
end
@process sleeper() begin
    work(5.0)
    note("sleeper wakes")
end
@process forever() begin
    hold(Inf)
    note("forever wakes")
end
@process longjob() begin
    work(10.0)
    note("longjob wakes")
end
@process negwork(out) begin
    out[] = try
        work(-1.0)
        nothing
    catch e
        e
    end
end
@process browser() begin
    note("browsing")
    hold(2.0)
    note("held")
    EventLoom.wait(1.0)
    note("waited")
end
@process boss(target) begin
    work(2.0)
    n = EventLoom.interrupt(target)
    note("interrupted, $(n.time) left")
    work(2.0)
    EventLoom.resume(target, n)
end

# Activities for the tests below
@activity serving(customer, idle; slow = 2) begin
    @start begin
        teller = pop!(idle)
        note("$teller starts $customer")
    end
    @duration teller == "Sue" ? 1 : slow
    @stop begin
        note("$teller stops $customer")
        push!(idle, teller)
    end
end
@activity pause(d = 0) begin @duration d end
@activity onlystop(xs...; k) begin
    @duration 1
    @stop note("stopped $xs $k")
end
@activity chain(i) begin
    @duration 1.0
    @stop begin
        note("link $i")
        i == 3 && stop_simulation(true)
        @schedule now chain(i + 1)
    end
end
@activity returning() begin
    @start begin
        return 1
    end
    @duration 1
end
@activity waiting() begin
    @start EventLoom.request(EventLoom.Resource(1))
    @duration 1
end

@activity guarded(name, ok, d = 1.0) begin      # ok is a Ref or a function
    @when ok isa Ref ? ok[] : ok()
    @start note("$name starts")
    @duration d
    @stop note("$name stops")
end
@activity teller_job(name, idle, d) begin
    @when !isempty(idle)
    @start begin
        teller = popfirst!(idle)
        note("$teller starts $name")
    end
    @duration d
    @stop push!(idle, teller)
end
@event set(ref, value) begin ref[] = value end
@activity counted(stats, idle, d) begin
    @stats stats
    @when !isempty(idle)
    @start teller = popfirst!(idle)
    @duration d
    @stop push!(idle, teller)
end
@activity unguarded(stats, d) begin
    @stats stats
    @duration d
end

# Processes for the Variable tests below
using EventLoom: Variable
@process stepper(v) begin              # v is 0 for t in [0, 5), 10 for [5, 10)
    work(5.0)
    v.value = 10.0
    work(5.0)
end
@process latecreator(out) begin        # created at t=10 at 100, 0 from t=12
    work(10.0)
    u = Variable(100.0)
    work(2.0)
    u.value = 0.0
    out[] = u
end


# Processes for the message-passing tests below
@process sign_server(log) begin
    for _ in 1:2
        r = @accept c sign_of(x) begin
            x > 0 && return "positive"
            "other"
        end
        push!(log, "took $r")
    end
    return
    push!(log, "never")                 # return here ends the process
end
@process asks_sign(s, x, log) begin
    push!(log, @send s sign_of(x))
end

@process selector(capacity, log) begin
    items = []
    while true
        @select begin
            @when length(items) < capacity begin
                @accept c put(x) begin
                    push!(items, x)
                    length(items)
                end
            end
            @when !isempty(items) begin
                @accept c take() begin
                    popfirst!(items)
                end
            end
        end
    end
end
@process putting(s, xs, log) begin
    for x in xs
        n = @send s put(x)
        push!(log, (current_time(), :put, x, n))
    end
end
@process taking(s, n, gap, log) begin
    for _ in 1:n
        x = @send s take()
        push!(log, (current_time(), :took, x))
        work(gap)
    end
end
@process chooser(log) begin
    work(5.0)
    done = 0
    while true
        value = @select begin
            @accept c a()
            begin
                @accept c b()
                push!(log, "b")
                done += 1
                "value b"
            end
            @when done == 2 begin
                @accept c close()
                break
            end
        end
        if value isa Process            # the value of an @accept by itself
            push!(log, "a")
            done += 1
            value = "value a"
        end
        push!(log, value)
        hold(0.0)                       # let the sender go on first
    end
    push!(log, "closed")
end
@process sending(s, what, log) begin
    what === :a ? (@send s a()) :
    what === :b ? (@send s b()) : (@send s close())
    push!(log, "sent $what")
end
@process one_branch(open) begin
    @select begin
        @when open begin
            @accept c ping()
        end
    end
end
# @select with @else: n times, take a ping or give up after d
@process ping_or_in(n, d, log) begin
    for _ in 1:n
        value = @select begin
            @accept c ping() begin
                "pinged"
            end
            @else in d begin
                "timed out"
            end
        end
        push!(log, (current_time(), value))
    end
end
@process ping_or_now(start, log) begin
    work(start)
    value = @select begin
        @accept c ping() begin
            "pinged"
        end
        @else now begin
            "nothing"
        end
    end
    push!(log, (current_time(), value))
end
@process ping_or_at(t, log) begin
    value = @select begin
        @accept c ping() begin
            "pinged"
        end
        @else at t begin
            "timed out"
        end
    end
    push!(log, (current_time(), value))
end
@process closed_or_in(d, log) begin
    value = @select begin
        @when false begin
            @accept c ping()
        end
        @else in d begin
            "held"
        end
    end
    push!(log, (current_time(), value))
end
@process pinging(s) begin
    @send s ping()
end
# @select with @send and @else: the sender gives up if s hasn't accepted by then
@process ping_within(s, d, log) begin
    value = @select begin
        begin
            r = @send s ping()
            "answered $r"
        end
        @else in d begin
            "gave up"
        end
    end
    push!(log, (current_time(), value))
end
@process ping_or_not(s, log) begin
    value = @select begin
        @send s ping()                  # by itself, its value is the response
        @else now begin
            "not ready"
        end
    end
    push!(log, (current_time(), value))
end
@process peer(i, peers) begin           # peers can hold the process itself
    i > 0 || error("peer failed")
end
mutable struct Holder                   # as in a user's model
    process::Any
end
@process held(holder) begin
    work(1.0)
end
@process pong_after(start, w) begin     # accepts one ping at start, w to answer
    work(start)
    @accept c ping() begin
        work(w)
        "pong"
    end
end

@process adder() begin
    r = @accept c add(x, y) begin
        work(1.0)                       # the body can take time
        x + y
    end
    note("replied $r")
end
@process asker(p) begin
    r = @send p add(2, 3)
    note("got $r")
end
@process doorman(out) begin
    out[] = @accept caller knock()
    note("let in")
end
@process knocker(p, d) begin
    hold(d)
    r = @send p knock()
    note("knocked, got $(repr(r))")
end
@process busyman() begin
    work(10.0)
    note("busy done")
    @accept c knock()
    note("busy let in")
end
@process nester(f) begin f() end
@process napper() begin
    EventLoom.suspend()
    note("napper wakes")
    @accept c knock()
    note("napper let in")
end
@process picky() begin
    @accept c second()
    note("got second")
    @accept c first()
    note("got first")
end
@process messenger(p, d, which) begin
    hold(d)
    which === :first ? (@send p first()) : (@send p second())
    note("$which accepted")
end
@process greeter(n) begin
    work(5.0)
    for _ in 1:n
        @accept c hello(who) begin
            note("greets $who")
        end
    end
end
@process visitor(p, who, d) begin
    hold(d)
    @send p hello(who)
end
@process selfish() begin
    @send EventLoom.current_process() knock()
end

# Processes and events for the Resource tests below
using EventLoom: Resource, @with_resource, Queue, FifoQueue, LifoQueue
@process shopper(r, name, d) begin
    @with_resource r begin
        note("$name starts")
        work(d)
        note("$name ends")
    end
end
@process taker(r, name, n, p, d) begin
    @with_resource r n priority=p begin
        note("$name starts")
        work(d)
    end
end
@process returner(r) begin                  # gives its 3 units back in parts
    EventLoom.request(r, 3)
    work(1.0)
    EventLoom.release(r)
    work(1.0)
    EventLoom.release(r, 2)
end
@process badrequest(r, n, p, out) begin
    out[] = try
        EventLoom.request(r, n; priority = p)
        nothing
    catch e
        e
    end
end
@process visit(stats, r, d; stop = false) begin
    @stats stats
    @with_resource r begin
        work(d)
        stop && stop_simulation(true)
    end
end
@process dozer(stats) begin
    @stats stats
    suspend()
end
@process quickexit(stats, early) begin
    @stats stats
    work(1.0)
    early && return nothing
    work(1.0)
    error("boom")
end
@process patient(r, name, t, d; n = 1, p = 0) begin
    got = @with_resource r n priority=p patience=t begin
        note("$name starts")
        work(d)
        name
    end
    note(isnothing(got) ? "$name gives up" : "$got ends")
end
@process asks(r, t, out) begin
    out[] = EventLoom.request(r; patience = t)
end
@process leaver(name, stats, wait_for) begin    # notes how it ends
    @stats stats
    try
        wait_for()
        note("$name carries on")
    catch e
        note("$name gets $(typeof(e))")
        rethrow()
    finally
        note("$name cleans up")
    end
end
@process tidier() begin                         # its cleanup takes time
    try
        work(10.0)
    finally
        work(2.0)
        note("tidied")
    end
end
@process stubborn() begin
    try
        work(10.0)
    catch
    end
    work(1.0)
    note("still here")
end
@event cancelling(p, out = Ref{Any}()) begin
    out[] = cancel(p)
    note("cancel gives $(out[])")
end
@process holder(r) begin
    EventLoom.request(r)
    note("holding")
end
@event freeit(r) begin
    EventLoom.release(r)
    note("freed by event")
end
@event snatch(p, out) begin             # interrupt p, keeping its notice
    out[] = EventLoom.interrupt(p)
    note("snatched")
end
@process crasher() begin
    work(2.0)
    note("crashing")
    error("boom")
end
@process overrelease(r, out) begin
    out[] = try
        EventLoom.release(r)
        nothing
    catch e
        e
    end
end

# Processes whose messages may never be answered
@process one_call(d = 0.0) begin                # accepts one knock, then ends
    @accept c knock()
    work(d)
end
@process careful(i, p) begin                    # notes why its message failed
    try
        @send p knock()
        note("$i let in")
    catch e
        e isa ArgumentError || rethrow()
        note("$i: $(e.msg)")
        work(1.0)
        note("$i carries on")
    end
end
@process knocks(p) begin @send p knock() end    # doesn't catch the error
@process slow_answer(fails) begin
    try
        @accept c knock() begin
            work(5.0)
            fails && error("boom")
        end
    catch e
        fails || rethrow()
        note("caught")
    end
    work(1.0)
    note("slow_answer ends")
end

@process looker(out) begin out[] = EventLoom.waiting_processes() end

# Messages whose arguments may not match
@event accepts_in_event() begin @accept c knock() end
@event answers_in_event() begin
    @accept c add(x, y) begin x + y end
end
@event selects_in_event() begin
    @select begin
        @accept c knock()
    end
end
@process tries(f) begin                         # notes the answer or the error
    try
        note("got $(repr(f()))")
    catch e
        e isa ArgumentError || rethrow()
        note(e.msg)
    end
end
@process typed() begin
    @accept c twice(x::Int, more...) begin 2x + length(more) end
end
@process plain() begin
    @accept c knock()
    note("plain let in")
end
@process puts(open_pair) begin                  # two branches with one name
    for _ in 1:2
        @select begin
            @accept c put(x) begin "one $x" end
            @when open_pair begin
                @accept c put(x, y) begin "two $x $y" end
            end
        end
        open_pair = true
    end
end

@process delegates(f) begin                     # calls f in another task
    err = try fetch(@async f()) catch e; e.task.exception end
    note(err isa ErrorException ? err.msg : repr(err))
    work(1.0)
    note("carries on")
end
@process sleeps_really() begin
    sleep(0.001)
    note("slept")
    note("fetched $(fetch(@async 1 + 1))")
    work(1.0)
    note("worked")
end

# Calls start_simulation while the simulation is already running
@event nested_start_event() begin
    start_simulation()
end

@process nested_start_process() begin
    start_simulation()
end

@testset "EventLoom.jl" begin
    @testset "Event" begin
        e = Event("manual", () -> 42)
        @test e isa EventLoom.ActiveElement
        @test e.name == "manual"
        @test e.proc() == 42
        @test sprint(show, e) == "Event manual"
    end

    @testset "Notice ordering" begin
        Notice = EventLoom.Notice
        a = Notice(1.0, tick())
        b = Notice(2.5, tick())
        c = Notice(2.5, nothing)
        @test a < b
        @test !(b < a)
        @test isless(a, b)
        @test sort([b, a]) == [a, b]
        @test minimum([b, c, a]) === a
    end

    @testset "Notice ties are first in, first out" begin
        Notice = EventLoom.Notice
        b = Notice(2.5, tick())
        c = Notice(2.5, nothing)
        @test c.seq > b.seq                 # insertion numbers increase
        @test b < c && !(c < b)             # equal times: earlier one first

        # Many notices at the same time come out in insertion order,
        # whatever order they are sorted from.
        same = [Notice(5.0, nothing) for _ in 1:20]
        @test sort(reverse(same)) == same
        @test minimum(reverse(same)) === first(same)

        # Time still comes first: a later insertion at an earlier time wins.
        late = Notice(1.0, nothing)
        @test late < first(same)

        # An explicit insertion number is used as given.
        x = Notice(3.0, nothing, 7)
        y = Notice(3.0, nothing, 3)
        @test x.seq == 7
        @test y < x
        @test sort([x, y]) == [y, x]
    end

    @testset "the future event list gives notices back in order" begin
        Notice = EventLoom.Notice
        heap = EventLoom.EventHeap()
        # Times with many ties, scheduled in a scrambled order
        times = [Float64(mod(7i, 13) ÷ 2) for i in 1:500]
        all = [Notice(t, nothing) for t in times]
        foreach(n -> EventLoom.event_schedule(n, heap), all)
        @test EventLoom.notices(heap) == sort(all)
        out = Notice[]
        while (n = EventLoom._pop_live!(heap)) !== nothing
            push!(out, n)
        end
        @test out == sort(all)                  # by time, ties first in, first out
        @test EventLoom._pop_live!(heap) === nothing
    end

    @testset "stale entries don't pile up in the future event list" begin
        # Each interrupt leaves a stale entry, due long after the run
        entries(sim) = length(sim.future_event_list.entries)
        sim = Simulation()
        others = 100
        ran = Float64[]
        @simulation sim begin
            p = napper()
            @schedule at 1e9 p
            for i in 1:20_000
                EventLoom.resume(p, EventLoom.interrupt(p))
                # Live entries among them are kept, and stay in order
                i % 200 == 0 && let t = Float64(mod(7i ÷ 200, others))
                    @schedule at t Event("live", () -> push!(ran, t))
                end
            end
            cancel(p)
            @test entries(sim) < 5_000
            @test length(EventLoom.notices(sim.future_event_list)) == others
            start_simulation()
        end
        @test ran == 0.0:99.0

        # A list with nothing stale in it keeps everything, in order
        heap = EventLoom.EventHeap()
        all = [EventLoom.Notice(Float64(mod(7919i, 5003)), Event("e", () -> nothing))
               for i in 1:10_000]
        foreach(n -> EventLoom.event_schedule(n, heap), all)
        @test length(heap.entries) == 10_000
        @test [EventLoom._pop_live!(heap) for _ in all] == sort(all)
    end

    @testset "an interrupted process's entry is skipped" begin
        # j is on the future event list until 10. Interrupted at 2, its heap
        # entry stays but is stale: the run doesn't wake it at 10
        empty!(RUN)
        out = Ref{Any}(nothing)
        listed = Ref{Any}(nothing)
        @simulation begin
            j = longjob()
            @schedule at 0.0 j
            @schedule at 2.0 snatch(j, out)
            @schedule at 3.0 Event("look", () -> (listed[] =
                map(n -> n.element, EventLoom.notices(
                    EventLoom.current_simulation().future_event_list))))
            start_simulation()
        end
        @test RUN == ["2.0: snatched"]
        @test listed[] == []
        @test out[].time == 8.0

        # A process resumed with a notice of its own making can be interrupted
        # again, and interrupting one that is due now explains the error
        empty!(RUN)
        err = Ref{Any}(nothing)
        left = Ref{Any}(nothing)
        @simulation begin
            n = napper()
            @schedule at 0.0 n
            @schedule at 1.0 Event("rouse", () -> EventLoom.resume(n, Notice(5.0, n)))
            @schedule at 2.0 snatch(n, out)
            @schedule at 3.0 Event("again", () -> begin
                left[] = out[].time
                EventLoom.schedule_now(out[])  # due now
                err[] = try EventLoom.interrupt(n) catch e; e end
            end)
            start_simulation()
        end
        @test left[] == 4.0                     # due at 6, interrupted at 2
        @test err[] isa ArgumentError
        @test RUN == ["2.0: snatched", "3.0: napper wakes"]
    end

    @testset "names are built when they're read" begin
        e = arrive("Bob", 3)
        @test getfield(e, :name) isa EventLoom.CallName
        @test e.name == "arrive(Bob, 3)"
        p = customer("Ann", 2)
        @test getfield(p, :name) isa EventLoom.CallName
        @test p.name == "customer(Ann, 2)"
        @test sprint(show, p) == "Process customer(Ann, 2) [created]"
        @test Event("manual", () -> 1).name == "manual"
    end

    @testset "names shorten long arguments" begin
        long = "x" ^ 200
        @test delayed(long).name == "delayed(" * "x" ^ 59 * "…)"
        @test delayed("x" ^ 60).name == "delayed(" * "x" ^ 60 * ")"
        @test length(delayed(rand(100_000)).name) < 80
        @test length(worker(rand(100_000), 1.0).name) < 80
        @test opts(1; a = long).name == "opts(1; a=" * "x" ^ 59 * "…)"
        @test delayed([1, 2, 3]).name == "delayed([1, 2, 3])"
        @test delayed("é" ^ 200).name == "delayed(" * "é" ^ 59 * "…)"
    end

    @testset "@event creates events without running them" begin
        empty!(LOG)
        e = arrive("Bob", 3)
        @test e isa Event
        @test e.name == "arrive(Bob, 3)"
        @test isempty(LOG)                  # body not run when created
        @test e.proc() == "Bob"
        @test LOG == ["arrive Bob 3"]
        @test sprint(show, e) == "Event arrive(Bob, 3)"
    end

    @testset "@event argument forms" begin
        @test tick().name == "tick()"
        @test delayed().name == "delayed(1)"
        @test delayed(7).name == "delayed(7)"
        @test delayed(7).proc() == 7
        @test batch(1, 2, 3).name == "batch(1, 2, 3)"
        @test batch(1, 2, 3).proc() == (1, (2, 3))
        @test batch(1).name == "batch(1)"
        @test_throws MethodError arrive("Bob", "three")   # n::Int enforced
    end

    @testset "@event keyword arguments" begin
        @test priority(1).name == "priority(1; level=0, label=none)"
        e = priority(1; level = 5, label = "hi")
        @test e.name == "priority(1; level=5, label=hi)"
        @test e.proc() == (1, 5, "hi")
        @test opts(1).name == "opts(1)"
        @test opts(1; a = 2, b = 3).name == "opts(1; a=2, b=3)"
        @test opts(1; a = 2).proc() == (1, (a = 2,))
    end

    @testset "@event rejects bad input" begin
        @test_throws ArgumentError @macroexpand @event notacall begin 1 end
        @test_throws ArgumentError @macroexpand @event f(x) x + 1
        @test_throws ArgumentError @macroexpand @event f(::Int) begin 1 end
    end

    @testset "@process creates processes without running them" begin
        p = customer("Bob", 3)
        @test p isa Process
        @test p isa EventLoom.ActiveElement
        @test p.name == "customer(Bob, 3)"
        @test p.state === :created
        @test !istaskstarted(p.task)        # body not run when created
        @test p.notice.element === p
        @test sprint(show, p) == "Process customer(Bob, 3) [created]"
        @test_throws MethodError customer("Bob", "three")
    end

    @testset "@process argument forms" begin
        @test idle().name == "idle()"
        @test withdefault().name == "withdefault(1)"
        @test withdefault(7).name == "withdefault(7)"
        @test group(1, 2, 3).name == "group(1, 2, 3)"
        @test group(1).name == "group(1)"
        @test prio(1).name == "prio(1; level=0, label=none)"
        @test prio(1; level = 5, label = "hi").name ==
              "prio(1; level=5, label=hi)"
        @test popts(1).name == "popts(1)"
        @test popts(1; a = 2, b = 3).name == "popts(1; a=2, b=3)"
    end

    @testset "@process rejects bad input" begin
        @test_throws ArgumentError @macroexpand @process notacall begin 1 end
        @test_throws ArgumentError @macroexpand @process f(x) x + 1
        @test_throws ArgumentError @macroexpand @process f(::Int) begin 1 end
    end

    @testset "@activity runs its start, then its stop after its duration" begin
        empty!(RUN)
        idle = ["Tom", "Sue"]
        a = serving("Ann", idle)
        @test a isa Activity && a isa EventLoom.ActiveElement
        @test a.name == "serving(Ann, [\"Tom\", \"Sue\"]; slow=2)"
        @test isempty(RUN)                          # creating it runs nothing
        @simulation begin
            @schedule at 0.0 a
            @schedule at 1.0 serving("Bob", idle; slow = 3)
            start_simulation()
        end
        # The duration depends on the teller the start picked, and each
        # activity keeps its own teller
        @test RUN == ["0.0: Sue starts Ann", "1.0: Tom starts Bob",
                      "1.0: Sue stops Ann", "4.0: Tom stops Bob"]
        @test idle == ["Sue", "Tom"]
    end

    @testset "@activity sections can be left out" begin
        @simulation begin
            @schedule in 1.0 pause(2.0)
            start_simulation()
            @test current_time() == 3.0
            @schedule now pause()                   # a default argument, 0
            start_simulation()
            @test current_time() == 3.0
        end
        empty!(RUN)
        @simulation begin
            @schedule immediate onlystop(1, 2; k = 3)
            start_simulation(until = 0.5)
            @test isempty(RUN)
            start_simulation()
        end
        @test RUN == ["1.0: stopped (1, 2) 3"]
    end

    @testset "activities can start others, and stop the simulation" begin
        empty!(RUN)
        status = @simulation begin
            @schedule at 0.0 chain(1)
            start_simulation()
        end
        @test RUN == ["1.0: link 1", "2.0: link 2", "3.0: link 3"]
        @test status === true
    end

    @testset "@when makes an activity wait for its condition" begin
        empty!(RUN)
        ok = Ref(false)
        @simulation begin
            @schedule at 1.0 guarded("a", ok)
            @schedule at 2.0 ping(2)                # checked, still false
            @schedule at 5.0 set(ok, true)
            @schedule at 5.0 ping(5)                # runs before a starts
            @schedule at 9.0 guarded("b", ok)       # true at once
            start_simulation(until = 4.0)
            @test [a.name for a in EventLoom.waiting_activities()] ==
                  ["guarded(a, $ok, 1.0)"]
            start_simulation()
            @test isempty(EventLoom.waiting_activities())
        end
        @test RUN == ["2.0: ping 2", "5.0: ping 5", "5.0: a starts",
                      "6.0: a stops", "9.0: b starts", "10.0: b stops"]
    end

    @testset "waiting activities start one at a time, in order" begin
        # Two tellers, and four jobs scheduled at once. d is scheduled at the
        # time a teller is freed, but c has waited longer
        empty!(RUN)
        idle = ["Tom", "Sue"]
        @simulation begin
            @schedule at 0.0 teller_job("a", idle, 3.0)
            @schedule at 0.0 teller_job("b", idle, 5.0)
            @schedule at 3.0 teller_job("d", idle, 1.0)
            @schedule at 0.0 teller_job("c", idle, 4.0)
            start_simulation()
        end
        @test RUN == ["0.0: Tom starts a", "0.0: Sue starts b",
                      "3.0: Tom starts c", "5.0: Sue starts d"]
        @test length(idle) == 2
        # One whose condition is true goes ahead of one that has waited longer
        empty!(RUN)
        @simulation begin
            @schedule at 0.0 guarded("never", Ref(false))
            @schedule at 1.0 guarded("ready", Ref(true))
            start_simulation()
        end
        @test RUN == ["1.0: ready starts", "2.0: ready stops"]
    end

    @testset "a run ends when only waiting activities are left" begin
        empty!(RUN)
        ok = Ref(false)
        sim = Simulation()
        @simulation sim begin
            @schedule at 1.0 guarded("a", ok)
            start_simulation()
            @test current_time() == 1.0
            start_simulation(until = 4.0)
            @test current_time() == 4.0
        end
        @test length(EventLoom.waiting_activities(sim)) == 1
        ok[] = true                         # changed between runs
        @simulation sim start_simulation()
        @test RUN == ["4.0: a starts", "5.0: a stops"]
        @test_throws ErrorException EventLoom.waiting_activities()
    end

    @testset "a condition can stop the simulation" begin
        empty!(RUN)
        ok = Ref(false)
        sim = Simulation()
        status = @simulation sim begin
            @schedule at 1.0 guarded("a", () -> ok[] || stop_simulation(false))
            @schedule at 5.0 ping(5)
            start_simulation()
        end
        @test status === false
        @test sim.time == 1.0
        @test length(EventLoom.waiting_activities(sim)) == 1
        ok[] = true                         # the run can be continued
        @simulation sim start_simulation()
        @test RUN == ["1.0: a starts", "2.0: a stops", "5.0: ping 5"]
    end

    @testset "local gives each activity and process its own variable" begin
        # As the manual says: without local, they would share the function's
        seen = []
        function model()
            server = "outer"
            @activity serve(k) begin
                @start local server = k
                @duration 3.0
                @stop push!(seen, server)
            end
            @process visit(k) begin
                local server = k
                work(3.0)
                push!(seen, server)
            end
            @simulation begin
                @schedule at 0.0 serve(1)
                @schedule at 1.0 serve(2)
                @schedule at 2.0 visit(3)
                @schedule at 2.5 visit(4)
                start_simulation()
            end
            return server
        end
        @test model() == "outer"
        @test seen == [1, 2, 3, 4]
    end

    @testset "a condition can look at a resource" begin
        empty!(RUN)
        r = Resource(1)
        @simulation begin
            @schedule at 0.0 shopper(r, "s", 3.0)
            @schedule at 1.0 guarded("a", () -> r.available.value > 0)
            start_simulation()
        end
        @test RUN == ["0.0: s starts", "3.0: s ends", "3.0: a starts",
                      "4.0: a stops"]
    end

    @testset "tracing shows an activity waiting" begin
        out = mktemp() do path, io
            redirect_stdout(io) do
                @simulation begin
                    current_trace!(true)
                    idle = [1]
                    @schedule at 0.0 teller_job("a", idle, 1.5)
                    start_simulation()
                end
            end
            close(io)
            read(path, String)
        end
        @test out == "    0.000: Activity teller_job(a, [1], 1.5) waiting\n" *
                     "    0.000: Activity teller_job(a, [1], 1.5) start\n" *
                     "    1.500: Activity teller_job(a, $(Int[]), 1.5) stop\n"
    end

    @testset "ActivityStats records waits, queue length and activity" begin
        # One teller. a runs 0-4; b waits from 1 to 4 and c from 2 to 6; b runs
        # 4-6, c 6-7; d starts at once at 9 and runs to 10
        for history in (true, false)
            s = ActivityStats("s"; history)
            idle = [1]
            @simulation begin
                for (t, d) in ((0.0, 4.0), (1.0, 2.0), (2.0, 1.0), (9.0, 1.0))
                    @schedule at t counted(s, idle, d)
                end
                start_simulation()
            end
            @test (s.wait.stats.n, s.wait.stats.max) == (4, 4.0)
            @test s.wait.stats.mean ≈ 1.75
            @test s.queue_length.stats.n == 10.0
            @test s.queue_length.stats.mean ≈ 0.7
            @test s.active.stats.mean ≈ 0.8
            @test (s.queue_length.value, s.active.value) == (0, 0)
            if history
                @test s.wait.history.data == [0.0, 3.0, 4.0, 0.0]
                # No entries for a and d, which start at once
                @test s.queue_length.history.data == [0, 1, 2, 1, 0]
            else
                @test isnothing(s.wait.history) && isnothing(s.active.history)
            end
        end
        @test string(ActivityStats()) == "ActivityStats activity"
    end

    @testset "ActivityStats match a Resource's statistics" begin
        rng = MersenneTwister(7)
        jobs = [(0.5 * i + rand(rng), 2 * rand(rng)) for i in 1:200]
        r = Resource(2)
        s = ActivityStats()
        @simulation begin
            for (t, d) in jobs
                @schedule at t taker(r, "x", 1, 0, d)
            end
            start_simulation()
        end
        @simulation begin
            idle = [1, 2]
            for (t, d) in jobs
                @schedule at t counted(s, idle, d)
            end
            start_simulation()
        end
        @test s.wait.history.data ≈ r.wait.history.data
        @test s.queue_length.stats.mean ≈ r.queue_length.stats.mean
        @test s.queue_length.stats.max == r.queue_length.stats.max > 1
        @test s.active.stats.mean ≈ r.allocated.stats.mean
    end

    @testset "ActivityStats over several runs and resets" begin
        # One teller, busy to 10. b waits from 0, and the other from 1
        s = ActivityStats()
        other = ActivityStats()
        idle = [1]
        @simulation begin
            @schedule at 0.0 counted(s, idle, 10.0)
            @schedule at 0.0 counted(s, idle, 1.0)
            @schedule at 1.0 counted(other, idle, 1.0)
            start_simulation(until = 4.0)
            @test s.wait.history.data == [0.0, 4.0]
            @test other.wait.history.data == [3.0]
            start_simulation(until = 6.0)
            @test s.wait.history.data == [0.0, 6.0]
            @test reset_stats!(s) === s
            @test (s.wait.stats.n, s.queue_length.value, s.active.value) == (0, 1, 1)
            start_simulation(until = 8.0)
            @test s.wait.history.data == [8.0]
            @test (s.active.stats.n, s.active.stats.mean) == (2.0, 1.0)
            start_simulation()
        end
        @test s.wait.history.data == [10.0]        # the full wait
        @test other.wait.history.data == [10.0]
        @test (s.queue_length.value, s.active.value) == (0, 0)
    end

    @testset "@stats without @when, and with nothing" begin
        s = ActivityStats()
        @simulation begin
            @schedule at 1.0 unguarded(s, 2.0)
            @schedule at 2.0 unguarded(s, 2.0)
            @schedule at 2.0 unguarded(nothing, 2.0)
            @schedule at 2.0 counted(nothing, [1], 2.0)
            start_simulation()
        end
        @test s.active.history.data == [0, 1, 2, 1, 0]
        @test (s.wait.stats.n, s.queue_length.stats.max) == (0, 0)
    end

    @testset "activities explain their errors" begin
        failure(activity) = try
            @simulation begin
                @schedule at 0.0 activity
                start_simulation()
            end
        catch e
            e.task.exception
        end
        for d in (-1.0, NaN, "long", nothing)
            e = failure(pause(d))
            @test e isa ArgumentError && occursin("duration of Activity pause", e.msg)
        end
        e = failure(returning())
        @test e isa ErrorException && occursin("return can't be used", e.msg)
        e = failure(guarded("a", Ref{Any}(1)))
        @test e isa ArgumentError && occursin("@when condition", e.msg)
        e = failure(unguarded(Variable(0), 1.0))
        @test e isa ArgumentError && occursin("@stats", e.msg)
        # An activity isn't a process, so it can't request a resource
        @test failure(waiting()) isa ErrorException
    end

    @testset "tracing shows an activity's start and stop" begin
        out = mktemp() do path, io
            redirect_stdout(io) do
                @simulation begin
                    current_trace!(true)
                    @schedule at 0.0 pause(1.5)
                    start_simulation()
                end
            end
            close(io)
            read(path, String)
        end
        @test out == "    0.000: Activity pause(1.5) start\n" *
                     "    1.500: Activity pause(1.5) stop\n"
    end

    @testset "@activity rejects bad input" begin
        @test_throws ArgumentError @macroexpand @activity f begin @duration 1 end
        @test_throws ArgumentError @macroexpand @activity f(x) x + 1
        @test_throws ArgumentError @macroexpand @activity f(x) begin 1 end
        @test_throws ArgumentError @macroexpand @activity f(x) begin end
        @test_throws ArgumentError @macroexpand @activity f(x) begin
            @start x
            @stop x
        end
        @test_throws ArgumentError @macroexpand @activity f(x) begin
            @stop x
            @duration x
        end
        @test_throws ArgumentError @macroexpand @activity f(x) begin
            @duration x
            @duration x
        end
        @test_throws ArgumentError @macroexpand @activity f(x) begin
            @duration
        end
        @test_throws ArgumentError @macroexpand @activity f(x) begin
            @start x
            @when x
            @duration x
        end
        @test_throws ArgumentError @macroexpand @activity f(x) begin
            @when x
            @stats x
            @duration x
        end
        @test_throws ArgumentError @macroexpand @activity f(x) begin
            @when x
        end
        @test_throws ArgumentError @macroexpand @activity f(x) begin
            @finish x
            @duration x
        end
    end

    @testset "@simulation runs the body in a new simulation" begin
        @test EventLoom.current_simulation() === nothing
        sim, task, control, t = @simulation begin
            (EventLoom.current_simulation(), current_task(),
             EventLoom.control_task(), EventLoom.current_time())
        end
        @test sim isa Simulation
        @test control === task              # control task is the body's task
        @test t == 0.0
        @test EventLoom.current_simulation() === nothing  # restored afterwards
    end

    @testset "@simulation sim uses the given simulation" begin
        mysim = Simulation()
        sim, task, control = @simulation mysim begin
            (EventLoom.current_simulation(), current_task(), mysim.control_task)
        end
        @test sim === mysim
        @test control === task              # set when the run starts
        @test task !== current_task()
        @test EventLoom.current_simulation() === nothing
        # The simulation expression is evaluated in the caller's scope
        @test (@simulation Simulation() begin 42 end) == 42
    end

    @testset "simulations nest" begin
        outer = Simulation()
        inner = Simulation()
        seen = @simulation outer begin
            during = @simulation inner begin
                EventLoom.current_simulation()
            end
            (during, EventLoom.current_simulation())
        end
        @test seen[1] === inner
        @test seen[2] === outer             # outer restored after inner
        @test EventLoom.current_simulation() === nothing
    end

    @testset "simulations can't run in different tasks at once" begin
        go = Base.Event()
        clock(t) = @simulation begin
            @schedule at t Event("wait", () -> Base.wait(go))
            start_simulation()
            current_time()
        end
        first = @async clock(5.0)
        yield()
        err = try @simulation(current_time()) catch e; e end
        @test err isa ErrorException
        @test occursin("another task", sprint(showerror, err))
        notify(go)
        @test fetch(first) == 5.0               # it is not disturbed
        @test EventLoom.current_simulation() === nothing
        @test clock(100.0) == 100.0             # nor is a later one

        # Nesting, in the body, an event and a process, still works
        inner() = @simulation begin
            @schedule at 7.0 Event("e", () -> nothing)
            start_simulation()
            current_time()
        end
        times = Float64[]
        @simulation begin
            push!(times, inner())
            @schedule at 1.0 Event("event", () -> push!(times, inner(), current_time()))
            @schedule at 2.0 nester(() -> push!(times, inner(), current_time()))
            start_simulation()
        end
        @test times == [7.0, 7.0, 1.0, 7.0, 2.0]
    end

    @testset "an interrupted simulation doesn't block the next" begin
        # As Ctrl-C does when the simulation is waiting for real time
        go = Base.Event()
        t = @async @simulation Base.wait(go)
        yield()
        schedule(t, InterruptException(); error = true)
        @test_throws TaskFailedException fetch(t)
        @test EventLoom.current_simulation() === nothing
        @test (@simulation current_time()) == 0.0
        notify(go)
        yield()
        @test EventLoom.current_simulation() === nothing
    end

    @testset "a simulation can be entered again in its own body" begin
        empty!(RUN)
        sim = Simulation()
        @simulation sim begin
            @schedule at 1.0 nester(() -> (work(0.5); note("worked")))
            @simulation sim @schedule at 2.0 ping(2)
            restored = sim.control_task === current_task()
            @test restored
            restored && start_simulation()      # or it would never return
        end
        @test RUN == ["1.5: worked", "2.0: ping 2"]
    end

    @testset "the process store explains that it needs a process" begin
        for f in (() -> EventLoom.current_process_store(:a),
                  () -> EventLoom.current_process_store!(:a, 1))
            err = @simulation try f() catch e; e end
            @test err isa ErrorException
            @test occursin("within a process", sprint(showerror, err))
        end
    end

    @testset "@simulation rethrows errors and still restores" begin
        err = try
            @simulation begin
                error("boom")
            end
            nothing
        catch e
            e
        end
        @test err isa TaskFailedException
        @test err.task.exception == ErrorException("boom")
        @test EventLoom.current_simulation() === nothing
    end

    @testset "process tracing uses @printf" begin
        out = mktemp() do path, io
            redirect_stdout(io) do
                @simulation begin
                    p = idle()
                    EventLoom.process_state!(p, :active)   # trace off
                    EventLoom.current_trace!(true)
                    EventLoom.process_state!(p, :working)  # trace on
                end
            end
            close(io)
            read(path, String)
        end
        @test out == "    0.000: Process idle() [working]\n"
    end

    @testset "@schedule immediate runs a process before what is already due" begin
        # q has suspended itself, and p hasn't started
        empty!(RUN)
        p = nester(() -> note("p starts"))
        q = nester(() -> (suspend(); note("q wakes")))
        @simulation begin
            @schedule at 0.0 q
            @schedule at 1.0 Event("go", () -> begin
                @schedule now ping("now")
                @schedule immediate p
                @schedule immediate q
                note("go ends")
            end)
            @schedule at 1.0 ping("at 1")
            start_simulation()
        end
        @test RUN == ["1.0: go ends", "1.0: q wakes", "1.0: p starts",
                      "1.0: ping now", "1.0: ping at 1"]
    end

    @testset "@schedule explains an unknown word" begin
        for (call, expected) in ((:(@schedule soon ping(1)), "'now' or 'immediate'"),
                                 (:(@schedule after 1.0 ping(1)), "'at' or 'in'"))
            err = try macroexpand(@__MODULE__, call) catch e; e end
            err isa LoadError && (err = err.error)
            @test err isa ArgumentError
            @test occursin(expected, err.msg)
        end
    end

    @testset "a notice without anything to run stops the run" begin
        # @schedule refuses this, but the internal schedule doesn't
        err = try
            @simulation begin
                EventLoom.schedule(Notice(1.0, nothing))
                start_simulation()
            end
        catch e
            e.task.exception
        end
        @test err isa ErrorException
        @test occursin("not an Event", err.msg)
    end

    @testset "@schedule explains what it can't schedule" begin
        # Checked by the @schedule itself, in each form, and not during the run
        nothings = (() -> @schedule(at, 1.0, nothing), () -> @schedule(in, 1.0, nothing),
                    () -> @schedule(now, nothing), () -> @schedule(immediate, nothing))
        functions = (() -> @schedule(at, 1.0, ping), () -> @schedule(in, 1.0, ping),
                     () -> @schedule(now, ping), () -> @schedule(immediate, ping))
        message(f) = @simulation try f(); "" catch e
            e isa ArgumentError ? e.msg : rethrow()
        end
        for f in nothings
            @test occursin("got nothing", message(f))
        end
        for f in functions
            @test occursin("ping(...)", message(f))
        end
        @test occursin("got 5", message(() -> @schedule now 5))
        # Nothing is scheduled
        @simulation begin
            @test_throws ArgumentError @schedule at 1.0 nothing
            start_simulation()
            @test current_time() == 0.0
        end
    end

    @testset "start_simulation runs events and processes in time order" begin
        empty!(RUN)
        @simulation begin
            @schedule at 0.0 worker("A", 2.0)
            @schedule at 1.0 worker("B", 0.5)
            @schedule in 3.0 ping(1)
            start_simulation()
        end
        @test RUN == ["0.0: A starts", "1.0: B starts", "1.5: B done",
                      "2.0: A done", "3.0: ping 1"]
    end

    @testset "equal times run in the order scheduled" begin
        # ping is scheduled for t=5 before sleeper reschedules itself for t=5,
        # even though sleeper's notice was created first
        empty!(RUN)
        @simulation begin
            p = sleeper()
            @schedule at 0.0 p
            @schedule at 5.0 ping("first")
            start_simulation()
        end
        @test RUN == ["5.0: ping first", "5.0: sleeper wakes"]
    end

    @testset "a process is active while it runs, also after a wait" begin
        states = Symbol[]
        p = nester(() -> begin
            push!(states, p.state)
            work(2.0)
            push!(states, p.state)
        end)
        @simulation begin
            @schedule at 0.0 p
            @schedule at 1.0 Event("look", () -> push!(states, p.state))
            start_simulation()
        end
        @test states == [:active, :working, :active]
    end

    @testset "resume continues for the time remaining" begin
        # longjob works until t=10; interrupted at t=2 (8 left), resumed at t=4
        empty!(RUN)
        @simulation begin
            j = longjob()
            @schedule at 0.0 j
            @schedule at 0.0 boss(j)
            start_simulation()
        end
        @test RUN == ["2.0: interrupted, 8.0 left", "12.0: longjob wakes"]
    end

    @testset "stop_simulation stops at once and returns the status" begin
        # From an event: the rest of its body and later events don't run
        empty!(RUN)
        status = @simulation begin
            @schedule at 0.0 worker("A", 3.0)
            @schedule at 1.0 halt(false)
            @schedule at 2.0 ping(1)
            start_simulation()
        end
        @test status === false
        @test RUN == ["0.0: A starts", "1.0: halt"]

        # From a process: no error is printed, and the process terminates
        empty!(RUN)
        out = mktemp() do path, io
            result = redirect_stdout(io) do
                @simulation begin
                    q = quitter(1.0, true)
                    @schedule at 0.0 q
                    @schedule at 2.0 ping(1)
                    (start_simulation(), q.state, current_time())
                end
            end
            close(io)
            (result, read(path, String))
        end
        @test out == ((true, :terminated, 1.0), "")
        @test RUN == ["1.0: quitter stops"]

        # succeed, fail, the default status, and a restart clears the status
        results = @simulation begin
            @schedule at 0.0 pass_event()
            a = start_simulation()
            @schedule at 1.0 fail_process()
            b = start_simulation()
            @schedule at 2.0 halt(nothing)
            c = start_simulation()
            @schedule at 3.0 ping(2)
            d = start_simulation()
            (a, b, c, d)
        end
        @test results === (true, false, nothing, nothing)
    end

    @testset "greet prints the versions" begin
        banner = sprint(EventLoom.greet)
        @test occursin("EventLoom.jl version $(pkgversion(EventLoom))", banner)
        @test occursin("Julia version $VERSION", banner)
    end

    @testset "seed makes a seed from several numbers" begin
        @test seed(1, 2, 3) == UInt32[1, 2, 3]
        @test seed(7) isa Vector{UInt32}
        @test_throws InexactError seed(-1)
        @test_throws MethodError seed()     # no numbers, no seed
        draw(ints...) = rand(MersenneTwister(seed(ints...)))
        @test draw(1, 2) == draw(1, 2)
        @test draw(1, 2) != draw(2, 1)
    end

    @testset "@schedule now and immediate evaluate their expression once" begin
        count = Ref(0)
        make() = (count[] += 1; ping(count[]))
        # Note: @test results inside a @simulation body run in another task,
        # and Julia 1.10 doesn't count them in the enclosing testset, so the
        # simulation bodies below return values and the checks run outside.
        list = @simulation begin
            @schedule now make()
            @schedule immediate make()
            copy(EventLoom.current_simulation().now_event_list)
        end
        @test count[] == 2
        @test length(list) == 2
        @test list[1].element.name == "ping(2)"   # immediate goes first
        @test list[2].element.name == "ping(1)"
    end

    @testset "work outside a process explains the error" begin
        err = @simulation begin
            try
                work(1.0)
            catch e
                e
            end
        end
        @test err == ErrorException("work, hold and wait must be called " *
                                    "within a process")
    end

    @testset "hold and EventLoom.wait pass time like work" begin
        empty!(RUN)
        @simulation begin
            @schedule at 1.0 browser()
            start_simulation()
        end
        @test RUN == ["1.0: browsing", "3.0: held", "4.0: waited"]
    end

    @testset "work with a negative delay explains the error" begin
        out = Ref{Any}(nothing)
        @simulation begin
            @schedule at 0.0 negwork(out)
            start_simulation()
        end
        @test out[] == ArgumentError("work, hold and wait need a delay of 0 or " *
                                     "more, got -1.0")
    end

    @testset "a scheduled or finished process can't be scheduled again" begin
        attempt(f) = try f(); nothing catch e; e end
        empty!(RUN)
        p, early, now_, late, after = @simulation begin
            p = sleeper()
            @schedule at 0.0 p
            early = attempt(() -> @schedule at 1.0 p)    # already scheduled
            now_ = attempt(() -> @schedule now p)
            start_simulation()
            late = attempt(() -> @schedule at 10.0 p)    # terminated
            after = attempt(() -> @schedule now p)
            (p, early, now_, late, after)
        end
        @test early isa ArgumentError && occursin("already scheduled", early.msg)
        @test now_ isa ArgumentError && occursin("already scheduled", now_.msg)
        @test late isa ArgumentError && occursin("has terminated", late.msg)
        @test after isa ArgumentError && occursin("has terminated", after.msg)
        @test RUN == ["5.0: sleeper wakes"]      # ran once, at its first time
        @test p.state === :terminated
        @test p.scheduled_in === nothing         # off the list once it ran

        # Being on another simulation's list doesn't count. (Interrupting takes
        # a process off the list: "resume continues for the time remaining"
        # resumes one, which would fail if it didn't.)
        listed = @simulation begin
            j = longjob()
            @schedule at 0.0 j
            on_list = j.scheduled_in === EventLoom.current_simulation()
            elsewhere = @simulation begin                  # a nested simulation
                attempt(() -> @schedule at 0.0 j) === nothing
            end
            (on_list, elsewhere)
        end
        @test listed == (true, true)

        # A finished process that reaches the run loop anyway is an error,
        # not a hang
        err = try
            @simulation begin
                q = idle()
                @schedule at 0.0 q
                start_simulation()
                push!(EventLoom.current_simulation().now_event_list, q.notice)
                start_simulation()
            end
            nothing
        catch e
            e
        end
        @test err isa TaskFailedException
        @test occursin("can't run again", err.task.exception.msg)
    end

    @testset "interrupting a process that isn't waiting explains the error" begin
        err = @simulation begin
            try
                EventLoom.interrupt(sleeper())
            catch e
                e
            end
        end
        @test err isa ArgumentError
        @test occursin("is not waiting on the future event list", err.msg)
    end

    @testset "schedule_now and schedule_immediate use the given simulation" begin
        other = Simulation()
        other.time = 7.0
        n1 = Notice(0.0, ping(1))
        n2 = Notice(0.0, ping(2))
        own_list = @simulation begin        # the current simulation is at 0
            EventLoom.schedule_now(other, n1)
            EventLoom.schedule_immediate(other, n2)
            copy(EventLoom.current_simulation().now_event_list)
        end
        @test n1.time == 7.0
        @test n2.time == 7.0
        @test other.now_event_list == [n2, n1]
        @test isempty(own_list)
    end

    @testset "Variable takes its type from the value" begin
        @test Variable(5) isa Variable{Int}
        @test Variable(2.5) isa Variable{Float64}
        @test Variable(5; data = :tally).value == 5
    end

    @testset "Var is Variable" begin
        @test Var === Variable
        @test Var(5) isa Variable{Int}
        @test Var{Float64}(; data = :tally)[] === 0.0
    end

    @testset "Variable{T} converts its first value, as later ones" begin
        for v in (Variable{Float64}(0), EventLoom.Var{Float64}(0),
                  Variable{Float64}(0; data = :tally, history = true))
            @test v isa Variable{Float64}
            @test v[] === 0.0
            v[] = 2.5
            @test v[] === 2.5
        end
        @test Variable{Float64}(3; data = :tally).stats.n == 1
        @test_throws InexactError Variable{Int}(1.5)
    end

    @testset "variables and simulations are printed briefly" begin
        sim = Simulation()
        v = @simulation sim begin
            v = Variable(2; history = true)
            foreach(t -> (@schedule at t ping(t)), 1:50)
            start_simulation(until = 20.0)
            v
        end
        n = getfield(v, :prev_update)
        @test sprint(show, v) == "Variable{Int64}(2)"
        @test sprint(show, MIME"text/plain"(), v) == "Variable{Int64}(2)"
        @test getfield(v, :prev_update) == n    # printing doesn't record
        @test sprint(show, sim) == "Simulation at time 20.0"
    end

    @testset "names and titles can be any string" begin
        name = SubString("bank tellers", 6)
        @test Resource(1, name).name == "tellers"
        @test Resource(name).name == "tellers"
        @test ActivityStats(name).name == "tellers"
        @test ProcessStats(name).name == "tellers"
        # print_stats writes to stdout
        out = mktemp() do path, io
            redirect_stdout(io) do
                print_stats(Variable(1); title = name)
            end
            flush(io)
            read(path, String)
        end
        @test startswith(out, "tellers\n")
    end

    @testset "Variable explains bad options and fields" begin
        for make in (() -> Variable(0; data = :sum), () -> Variable{Int}(; data = :sum))
            err = try make() catch e; e end
            @test err isa ArgumentError
            @test occursin("got sum", err.msg)
        end
        v = Variable(0)
        @test_throws ArgumentError v.mean           # it is v.stats.mean
        @test_throws ArgumentError v.mean = 1
    end

    @testset "a value can't last a negative time" begin
        stats = EventLoom.AccumulatedStats{Int}(1)
        history = EventLoom.AccumulatedHistory{Int}(1)
        @test_throws ArgumentError EventLoom.update!(stats, 2, -1.0)
        @test_throws ArgumentError EventLoom.update!(history, 2, -1.0)
        @test (stats.n, stats.max, history.data) == (0.0, 1, [1])   # unchanged
    end

    @testset "Variable without a value can keep history" begin
        v = Variable{Float64}(; history = true)
        @test v.value == 0.0
        @test v.history.data == [0.0]
    end

    @testset "Variable statistics can be read after the simulation" begin
        v = Variable(0.0)
        @simulation begin
            @schedule at 0.0 stepper(v)
            start_simulation()
        end
        @test v.stats.n == 10.0             # brought up to the final time
        @test v.stats.mean == 5.0
        @test (v.stats.min, v.stats.max) == (0.0, 10.0)
    end

    @testset "Variable works outside a simulation" begin
        v = Variable(1.0; data = :tally)
        v.value = 3.0
        @test v.stats.n == 2
        @test v.stats.mean == 2.0
    end

    @testset "v[] reads and sets the value of a Variable" begin
        v = Variable(1.0; data = :tally, history = true)
        @test v[] === 1.0
        @test (v[] = 3) == 3                 # an Int, converted to 3.0
        @test v[] === v.value === 3.0
        v[] += 2
        v[] -= 1
        @test v.history.data == [1.0, 3.0, 5.0, 4.0]
        @test (v.stats.n, v.stats.max) == (4, 5.0)
        @test setindex!(v, 4.0) === v
        n = Variable(1; data = :tally)
        @test_throws InexactError n[] = 2.5
        @test (n[], n.stats.n) == (1, 1)     # nothing recorded
        @test_throws MethodError n[1]

        # Time-weighted, and within a resource
        level = Variable(0)
        @simulation begin
            r = Resource(2)
            @schedule at 1.0 Event("up", () -> (level[] += 4))
            @schedule at 3.0 Event("down", () -> (level[] = 0))
            @schedule at 4.0 Event("end", () -> nothing)
            start_simulation()
            @test (r.available[], r.allocated[], r.queue_length[]) == (2, 0, 0)
        end
        @test level.stats.n == 4.0
        @test level.stats.mean ≈ 2.0         # 4 for 2 of the 4 time units
    end

    @testset "Variable records values of any type, converted" begin
        w = Variable(0.0; data = :tally)
        w.value = 2.0
        w.value = 4                          # an Int, converted to 4.0
        @test w.value === 4.0
        @test w.stats.n == 3
        @test w.stats.sum == 6.0
        n = Variable(1; data = :tally)
        @test_throws InexactError n.value = 2.5
        @test n.stats.n == 1                 # nothing recorded
        @test_throws ArgumentError w.history = nothing
    end

    @testset "Variable created mid-run counts from its creation" begin
        out = Ref{Any}(nothing)
        @simulation begin
            @schedule at 0.0 latecreator(out)
            start_simulation()
        end
        u = out[]
        @test u.prev_update == 12.0
        @test u.stats.n == 2.0               # t in [10, 12), not [0, 12)
        @test u.stats.mean == 100.0
    end

    @testset "values that last no time aren't counted" begin
        sets(v, values...) = Event("set", () -> foreach(x -> v[] = x, values))
        # 50 and -50 are replaced at once, so only 1 and 2 last
        v = Variable(1; history = true)
        @simulation begin
            @schedule at 5.0 sets(v, 50, -50, 1)
            @schedule at 6.0 sets(v, 50, 2)
            start_simulation(until = 10.0)
        end
        @test (v.stats.min, v.stats.max, v.stats.n) == (1, 2, 10.0)
        @test v.history.data == [1, 2]
        @test v.history.durations == [6.0, 4.0]

        # The first value too, and one set just as the run ends, which is
        # still the last entry of the history
        v = Variable(9; history = true)
        @simulation begin
            @schedule at 0.0 sets(v, 8, 3)
            @schedule at 4.0 sets(v, 7)
            start_simulation()
        end
        @test (v.stats.min, v.stats.max, v.stats.n) == (3, 3, 4.0)
        @test v.history.data == [3, 7]
        @test v.history.durations == [4.0, 0.0]
        @test v[] == 7

        # Before any time has passed, they are the latest value
        v = Variable(1)
        v[] = 5
        @test (v.stats.min, v.stats.max) == (5, 5)

        # Every tallied value counts
        v = Variable{Int}(data = :tally, history = true)
        @simulation begin
            @schedule at 1.0 sets(v, 50, 1)
            start_simulation()
        end
        @test (v.stats.min, v.stats.max, v.history.data) == (1, 50, [50, 1])
    end

    @testset "a unit handed straight to the next process stays in use" begin
        r = Resource(1)
        @simulation begin
            for i in 1:4
                @schedule at 0.0 shopper(r, "s$i", 5.0)
            end
            start_simulation(until = 18.0)
        end
        @test (r.allocated.stats.min, r.allocated.stats.max) == (1, 1)
        @test r.available.stats.max == 0
        @test (r.allocated.history.data, r.allocated.history.durations) ==
              ([1], [18.0])
    end

    @testset "variance is never negative" begin
        st = EventLoom.TalliedStats{Float64}(0.1)
        EventLoom.update!(st, 0.1)
        EventLoom.update!(st, 0.1)           # rounds to a negative variance
        @test EventLoom.variance(st) == 0.0
        @test EventLoom.stddev(st) == 0.0
        t = EventLoom.TalliedStats{Float64}(1.0)
        foreach(x -> EventLoom.update!(t, x), (2.0, 3.0, 4.0))
        @test EventLoom.variance(t) == 1.25
        @test isnan(EventLoom.variance(EventLoom.TalliedStats{Float64}()))
    end

    @testset "statistics stay accurate for large values" begin
        # Sums of values and of squares gave a variance of 0.0 here
        big = EventLoom.TalliedStats{Float64}()
        foreach(x -> EventLoom.update!(big, x), (1e9 + 1, 1e9 + 2, 1e9 + 3))
        @test big.mean == 1e9 + 2
        @test big.variance ≈ 2 / 3
        @test big.sum == 3e9 + 6

        # Integers are converted first, so squaring them can't overflow
        ints = EventLoom.TalliedStats{Int}()
        foreach(x -> EventLoom.update!(ints, x), (4_000_000_000, 4_000_000_002))
        @test ints.mean == 4_000_000_001
        @test ints.variance == 1.0

        # Time-weighted: 1e9 for 3 time units, 1e9 + 4 for 1
        acc = EventLoom.AccumulatedStats{Float64}(1e9)
        EventLoom.update!(acc, 1e9, 3.0)
        EventLoom.update!(acc, 1e9 + 4, 1.0)
        @test acc.n == 4.0
        @test acc.mean == 1e9 + 1
        @test acc.variance ≈ 3.0                 # (3*1 + 1*9) / 4
        @test acc.sum == 4e9 + 4

        # A value that lasts no time changes nothing, not even min and max
        EventLoom.update!(acc, 5.0, 0.0)
        @test (acc.n, acc.mean, acc.min) == (4.0, 1e9 + 1, 1e9)
        @test isnan(EventLoom.AccumulatedStats{Float64}().mean)
    end

    @testset "Resource serves processes in arrival order" begin
        # One unit; arrivals at 0, 1, 2 each hold it for 2: waits 0, 1, 2
        empty!(RUN)
        r = Resource(1, "server")
        @simulation begin
            for (i, t) in enumerate((0.0, 1.0, 2.0))
                @schedule at t shopper(r, "c$i", 2.0)
            end
            start_simulation()
        end
        @test RUN == ["0.0: c1 starts", "2.0: c1 ends", "2.0: c2 starts",
                      "4.0: c2 ends", "4.0: c3 starts", "6.0: c3 ends"]
        @test (r.wait.stats.n, r.wait.stats.mean) == (3, 1.0)
        @test r.queue_length.stats.mean == 0.5     # 3 queue-time units / 6
        @test (r.available.value, r.allocated.value) == (1, 0)
    end

    @testset "Resource records zero waits for queued requests" begin
        # The second request queues at t=0 and is granted at t=0
        r = Resource(1)
        @simulation begin
            @schedule at 0.0 shopper(r, "a", 0.0)
            @schedule at 0.0 shopper(r, "b", 0.0)
            start_simulation()
        end
        @test r.wait.stats.n == 2
        @test r.wait.stats.mean == 0.0
    end

    @testset "Resource records the waits of processes still queued at the end" begin
        # One unit; a, b and c arrive at 0 and each hold it for 10. The run
        # stops at 15: a waited 0, b 10, and c, still queued, 15 so far
        empty!(RUN)
        r = Resource(1)
        waits = @simulation begin
            for name in ("a", "b", "c")
                @schedule at 0.0 shopper(r, name, 10.0)
            end
            @schedule at 15.0 halt(nothing)
            start_simulation()
            first_run = (r.wait.stats.n, r.wait.stats.mean, r.queue_length.value)
            start_simulation()                  # c is served at 20 on restart
            (first_run, (r.wait.stats.n, r.wait.stats.mean))
        end
        @test waits[1][1] == 3 && waits[1][2] ≈ 25 / 3 && waits[1][3] == 1
        # c's wait so far is replaced by its full wait, 20, not added to it
        @test waits[2][1] == 3 && waits[2][2] ≈ 10.0
        @test r.wait.history.data == [0.0, 10.0, 20.0]
        @test r.wait.stats.max == 20.0
        @test RUN[end] == "30.0: c ends"
    end

    @testset "continuing a run replaces the waits so far, however often" begin
        # a holds the unit until 10. b is still queued at each stop
        for history in (true, false)
            r = Resource(1; history)
            seen = @simulation begin
                @schedule at 0.0 shopper(r, "a", 10.0)
                @schedule at 0.0 shopper(r, "b", 1.0)
                @schedule at 4.0 halt(nothing)
                @schedule at 7.0 halt(nothing)
                map(1:4) do _                   # the fourth has nothing to run
                    start_simulation()
                    (r.wait.stats.n, r.wait.stats.max, r.wait.stats.sum,
                     r.wait.value)
                end
            end
            @test seen == [(2, 4.0, 4.0, 4.0), (2, 7.0, 7.0, 7.0),
                           (2, 10.0, 10.0, 10.0), (2, 10.0, 10.0, 10.0)]
            history && @test r.wait.history.data == [0.0, 10.0]
        end
    end

    @testset "waits that end between two runs" begin
        # b gets the unit while the run is stopped at 4, so its wait is 4
        r = Resource(1)
        @simulation begin
            @schedule at 0.0 holder(r)
            @schedule at 0.0 shopper(r, "b", 1.0)
            @schedule at 4.0 halt(nothing)
            start_simulation()
            release(r)
            start_simulation()
        end
        @test r.wait.history.data == [0.0, 4.0]
        @test (r.wait.stats.n, r.wait.stats.max) == (2, 4.0)
        # b is interrupted at 4 and resumed, to ask again at 6, when the unit
        # is still taken: its wait is the whole time to 10
        r = Resource(1)
        @simulation begin
            b = shopper(r, "b", 1.0)
            @schedule at 0.0 shopper(r, "a", 10.0)
            @schedule at 0.0 b
            @schedule at 4.0 halt(nothing)
            start_simulation()
            notice = interrupt(b)
            notice.time = 2.0
            resume(b, notice)
            start_simulation()
        end
        @test r.wait.history.data == [0.0, 10.0]
    end

    @testset "continuing a run keeps waits another simulation recorded" begin
        r = Resource(1)
        sim = Simulation()
        @simulation sim begin
            @schedule at 0.0 holder(r)
            @schedule at 0.0 shopper(r, "x", 1.0)
            @schedule at 5.0 halt(nothing)
            start_simulation()
        end
        @simulation begin
            @schedule at 0.0 shopper(r, "y", 1.0)
            @schedule at 3.0 halt(nothing)
            start_simulation()
        end
        @simulation sim start_simulation()
        @test r.wait.history.data == [0.0, 5.0, 3.0]
        @test r.wait.stats.n == 3
    end

    @testset "a resource used in two simulations records both runs' waits" begin
        # The unit is taken in the first run and never released. In the first
        # run the shopper queues and is still waiting at 5. In the second, the
        # holder and the shopper both queue, and are still waiting at 3
        r = Resource(1)
        sims = map((5.0, 3.0)) do stop
            @simulation begin
                @schedule at 0.0 holder(r)
                @schedule at 0.0 shopper(r, "x", 1.0)
                @schedule at stop ping(stop)
                start_simulation()
                EventLoom.current_simulation()
            end
        end
        @test all(sim -> r in sim.resources, sims)
        @test r.registered_in === sims[2]
        @test r.wait.history.data == [0.0, 5.0, 3.0, 3.0]
    end

    @testset "processes can take several units at once" begin
        # a takes 2 of 3. b needs 2, so it waits, and c, which needs 1, waits
        # behind it though 1 is free. At 10 both can start
        empty!(RUN)
        r = Resource(3)
        @simulation begin
            @schedule at 0.0 taker(r, "a", 2, 0, 10.0)
            @schedule at 1.0 taker(r, "b", 2, 0, 10.0)
            @schedule at 2.0 taker(r, "c", 1, 0, 10.0)
            start_simulation(until = 5.0)
            @test (r.available.value, r.allocated.value) == (1, 2)
            @test r.queue_length.value == 2          # processes, not units
            start_simulation()
        end
        @test RUN == ["0.0: a starts", "10.0: b starts", "10.0: c starts"]
        @test r.wait.history.data == [0.0, 9.0, 8.0]
        @test r.allocated.history.data == [2, 3, 0]
        @test (r.available.value, r.allocated.value) == (3, 0)
        # An unlimited resource counts them
        u = Resource()
        @simulation begin
            @schedule at 0.0 taker(u, "a", 5, 0, 2.0)
            start_simulation()
        end
        @test (u.allocated.stats.max, u.allocated.value) == (5, 0)
    end

    @testset "units can be given back in parts" begin
        empty!(RUN)
        r = Resource(3)
        @simulation begin
            @schedule at 0.0 returner(r)
            @schedule at 0.5 taker(r, "a", 1, 0, 5.0)
            @schedule at 0.5 taker(r, "b", 2, 0, 5.0)
            start_simulation()
        end
        @test RUN == ["1.0: a starts", "2.0: b starts"]
    end

    @testset "a resource without a limit stays unlimited" begin
        r = Resource("customers")
        seen = Int[]
        look() = push!(seen, r.available[], r.allocated[])
        @simulation begin
            @schedule at 0.0 shopper(r, "a", 2.0)
            @schedule at 0.0 shopper(r, "b", 2.0)
            @schedule at 1.0 Event("look", look)
            start_simulation()
            look()
        end
        @test seen == [typemax(Int), 2, typemax(Int), 0]
    end

    @testset "higher priorities are served first" begin
        empty!(RUN)
        r = Resource(1)
        @simulation begin
            @schedule at 0.0 taker(r, "a", 1, 0, 10.0)
            for (name, p) in (("b", 0), ("c", 2), ("d", -1), ("e", 2), ("f", 0.5))
                @schedule at 1.0 taker(r, name, 1, p, 1.0)
            end
            start_simulation()
        end
        # c doesn't take the unit from a; c and e tie, in the order they asked
        @test RUN == ["0.0: a starts", "10.0: c starts", "11.0: e starts",
                      "12.0: f starts", "13.0: b starts", "14.0: d starts"]
        # b waits for 2 units with 1 free. c has the same priority, so it
        # waits behind b. d's is higher, so it takes the free unit at once
        empty!(RUN)
        r = Resource(2)
        @simulation begin
            @schedule at 0.0 taker(r, "a", 1, 0, 10.0)
            @schedule at 1.0 taker(r, "b", 2, 0, 1.0)
            @schedule at 2.0 taker(r, "c", 1, 0, 1.0)
            @schedule at 3.0 taker(r, "d", 1, 1, 1.0)
            start_simulation()
        end
        @test RUN == ["0.0: a starts", "3.0: d starts", "10.0: b starts",
                      "11.0: c starts"]
    end

    @testset "interrupting the first in the queue lets the next ones go" begin
        # b, which needs both units, holds up c and d. When b is interrupted at
        # 3, c takes the free unit. b is resumed at 4 and asks again, behind d
        empty!(RUN)
        r = Resource(2)
        out = Ref{Any}()
        @simulation begin
            b = taker(r, "b", 2, 0, 1.0)
            @schedule at 0.0 taker(r, "a", 1, 0, 10.0)
            @schedule at 1.0 b
            @schedule at 2.0 taker(r, "c", 1, 0, 3.0)
            @schedule at 2.0 taker(r, "d", 1, 0, 1.0)
            @schedule at 3.0 snatch(b, out)
            start_simulation(until = 4.0)
            EventLoom.resume(b, out[])
            start_simulation()
        end
        @test RUN == ["0.0: a starts", "3.0: snatched", "3.0: c starts",
                      "6.0: d starts", "10.0: b starts"]
        @test r.wait.history.data == [0.0, 1.0, 4.0, 9.0]
        @test (length(r.queue), r.queue_length.value, r.available.value) == (0, 0, 2)
    end

    @testset "requests and releases check their arguments" begin
        r = Resource(2, "pair")
        out = Ref{Any}()
        for (n, p) in ((0, 0), (-1, 0), (3, 0), (1, NaN))
            @simulation begin
                @schedule at 0.0 badrequest(r, n, p, out)
                start_simulation()
            end
            @test out[] isa ArgumentError
        end
        @test (r.available.value, r.allocated.value, r.wait.stats.n) == (2, 0, 0)
        @simulation begin
            @schedule at 0.0 badrequest(r, 1, 0, out)
            start_simulation()
            @test isnothing(out[])
            @test_throws ArgumentError release(r, 2)
            @test_throws ArgumentError release(r, 0)
            @test r.allocated.value == 1
            release(r)
        end
        @test_throws ArgumentError @macroexpand @with_resource r
        @test_throws ArgumentError @macroexpand @with_resource r 1 2 begin end
        @test_throws ArgumentError @macroexpand @with_resource r prio=2 begin end
    end

    @testset "the trace shows the number of units" begin
        out = mktemp() do path, io
            redirect_stdout(io) do
                @simulation begin
                    current_trace!(true)
                    r = Resource(3, "cranes")
                    @schedule at 0.0 taker(r, "a", 2, 0, 1.0)
                    @schedule at 5.0 taker(r, "b", 1, 0, 1.0)
                    start_simulation()
                end
            end
            close(io)
            read(path, String)
        end
        @test occursin("acquired 2 units of Resource cranes\n", out)
        @test occursin("released 2 units of Resource cranes\n", out)
        @test occursin("acquired Resource cranes\n", out)
    end

    @testset "ProcessStats records processes in the system" begin
        # One unit: a is there 0-5, b 1-10 and c 12-17
        for history in (true, false)
            r = Resource(1)
            s = ProcessStats("s"; history)
            @simulation begin
                for t in (0.0, 1.0, 12.0)
                    @schedule at t visit(s, r, 5.0)
                end
                @schedule at 2.0 visit(nothing, Resource(1), 1.0)   # not recorded
                start_simulation()
            end
            @test (s.time_in_system.stats.n, s.time_in_system.stats.max) == (3, 9.0)
            @test s.time_in_system.stats.mean ≈ 19 / 3
            @test s.in_system.stats.n == 17.0
            @test s.in_system.stats.mean ≈ 19 / 17
            @test s.in_system.value == 0
            if history
                @test s.time_in_system.history.data == [5.0, 9.0, 5.0]
                @test s.in_system.history.data == [1, 2, 1, 0, 1, 0]
            else
                @test isnothing(s.in_system.history)
                @test isnothing(s.time_in_system.history)
            end
        end
        @test string(ProcessStats()) == "ProcessStats process"
    end

    @testset "ProcessStats counts until a process ends, however it ends" begin
        # One that returns early, one that fails and one that stops the run
        s = ProcessStats()
        @simulation begin
            @schedule at 0.0 quickexit(s, true)
            start_simulation()
        end
        @test (s.time_in_system.history.data, s.in_system.value) == ([1.0], 0)
        s = ProcessStats()
        @test_throws TaskFailedException @simulation begin
            @schedule at 0.0 quickexit(s, false)
            start_simulation()
        end
        @test (s.time_in_system.history.data, s.in_system.value) == ([2.0], 0)
        s = ProcessStats()
        @simulation begin
            @schedule at 0.0 visit(s, Resource(1), 3.0; stop = true)
            @test start_simulation() === true
        end
        @test (s.time_in_system.history.data, s.in_system.value) == ([3.0], 0)
        # A process that is never started doesn't count
        visit(s, Resource(1), 3.0)
        @test s.in_system.value == 0
    end

    @testset "ProcessStats over several runs and resets" begin
        r = Resource(1)
        s = ProcessStats()
        other = ProcessStats()
        @simulation begin
            @schedule at 0.0 visit(s, r, 10.0)
            @schedule at 1.0 visit(s, r, 2.0)
            @schedule at 2.0 dozer(other)
            start_simulation(until = 4.0)
            @test s.time_in_system.history.data == [4.0, 3.0]  # as they came
            @test other.time_in_system.history.data == [2.0]
            start_simulation(until = 6.0)
            @test s.time_in_system.history.data == [6.0, 5.0]
            @test reset_stats!(s) === s
            @test (s.time_in_system.stats.n, s.in_system.value) == (0, 2)
            start_simulation()
            @test current_time() == 12.0
        end
        @test s.time_in_system.history.data == [10.0, 11.0]    # the full times
        @test s.in_system.history.data == [2, 1, 0]
        # Suspended for good, so still in the system
        @test (other.in_system.value, other.time_in_system.history.data) == (1, [10.0])
    end

    @testset "the @stats of a process is checked" begin
        e = try
            @simulation begin
                @schedule at 0.0 visit(ActivityStats(), Resource(1), 1.0)
                start_simulation()
            end
        catch err
            err.task.exception
        end
        @test e isa EventLoom.ProcessError && e.exception isa ArgumentError
        @test occursin("must be a ProcessStats", e.exception.msg)
        @test_throws ArgumentError @macroexpand @process f(x) begin
            work(1.0)
            @stats x
        end
        @test_throws ArgumentError @macroexpand @process f(x) begin
            @stats x
            @stats x
        end
        @test_throws ArgumentError @macroexpand @process f(x) begin
            @stats
        end
    end

    @testset "cancel ends a process whatever it is waiting for" begin
        never() = EventLoom.request(busy[])
        busy = Ref{Any}()
        for (what, wait_for) in (("clock", () -> work(10.0)),
                                 ("queue", never),
                                 ("suspended", suspend),
                                 ("message", () -> (@accept c knock())),
                                 ("reply", () -> (@send deaf[] knock())))
            empty!(RUN)
            busy[] = Resource(1)
            s = ProcessStats()
            @simulation begin
                global deaf = Ref(sleeper())
                p = leaver(what, s, wait_for)
                @schedule at 0.0 deaf[]
                @schedule at 0.0 holder(busy[])
                @schedule at 1.0 p
                @schedule at 3.0 cancelling(p)
                @schedule at 3.0 ping("after")
                @schedule at 4.0 cancelling(p)
                start_simulation()
                @test p.state === :terminated
                @test isempty(busy[].queue) && busy[].queue_length.value == 0
                @test isempty(deaf[].queue)
            end
            @test RUN == ["0.0: holding", "3.0: cancel gives true",
                          "3.0: $what gets EventLoom.CancelProcess",
                          "3.0: $what cleans up", "3.0: ping after",
                          "4.0: cancel gives false", "5.0: sleeper wakes"]
            @test s.time_in_system.history.data == [2.0]
            @test s.in_system.value == 0
            @test busy[].wait.stats.n == 1              # only the holder's
            @test busy[].abandoned.history.data == (what == "queue" ? [2.0] : [])
        end
    end

    @testset "cancel in a resource's queue, after an answered message" begin
        empty!(RUN)
        r = Resource(1)
        @simulation begin
            d = one_call()
            p = leaver("p", nothing, () -> begin
                @send d knock()
                @with_resource r begin note("never") end
            end)
            @schedule at 0.0 d
            @schedule at 0.0 shopper(r, "s", 9.0)
            @schedule at 1.0 p
            @schedule at 3.0 cancelling(p)
            start_simulation()
        end
        @test RUN == ["0.0: s starts", "3.0: cancel gives true",
                      "3.0: p gets EventLoom.CancelProcess", "3.0: p cleans up",
                      "9.0: s ends"]
        @test r.abandoned.history.data == [2.0]
        @test r.queue_length[] == 0
    end

    @testset "cancel gives back units" begin
        # a holds the unit and is cancelled, so b gets it
        empty!(RUN)
        r = Resource(1)
        @simulation begin
            a = taker(r, "a", 1, 0, 10.0)
            @schedule at 0.0 a
            @schedule at 1.0 taker(r, "b", 1, 0, 2.0)
            @schedule at 3.0 cancelling(a)
            start_simulation()
        end
        @test RUN == ["0.0: a starts", "3.0: cancel gives true", "3.0: b starts"]
        @test (r.available.value, r.allocated.value) == (1, 0)
        # Cancelling b, first in the queue, lets c, which needs fewer, go
        empty!(RUN)
        r = Resource(2)
        @simulation begin
            b = taker(r, "b", 2, 0, 1.0)
            @schedule at 0.0 taker(r, "a", 1, 0, 10.0)
            @schedule at 1.0 b
            @schedule at 2.0 taker(r, "c", 1, 0, 1.0)
            @schedule at 3.0 cancelling(b)
            start_simulation()
        end
        @test RUN == ["0.0: a starts", "3.0: cancel gives true", "3.0: c starts"]
    end

    @testset "a process cancelled as it is handed a unit gives it back" begin
        # At 5 the unit goes to b, which is cancelled before it runs again
        empty!(RUN)
        r = Resource(1)
        @simulation begin
            b = taker(r, "b", 1, 0, 1.0)
            @schedule at 0.0 holder(r)
            @schedule at 1.0 b
            @schedule at 2.0 taker(r, "c", 1, 0, 1.0)
            @schedule at 5.0 EventLoom.Event("both", () -> begin
                release(r)
                @test r.allocated.value == 1        # b has it
                @test cancel(b)
                @test !cancel(b)                    # already cancelled
            end)
            start_simulation()
        end
        @test RUN == ["0.0: holding", "5.0: c starts"]
        @test (r.available.value, r.allocated.value, length(r.queue)) == (1, 0, 0)
    end

    @testset "cancel before a process starts, or while interrupted" begin
        empty!(RUN)
        s = ProcessStats()
        out = Ref{Any}()
        @simulation begin
            due = leaver("due", s, () -> nothing)
            now = leaver("now", s, () -> nothing)
            idle = leaver("idle", s, () -> nothing)
            @schedule at 5.0 due
            @schedule now now
            @test all(cancel, (due, now, idle))
            @test all(p -> p.state === :terminated, (due, now, idle))
            p = sleeper()
            @schedule at 0.0 p
            @schedule at 1.0 snatch(p, out)
            @schedule at 2.0 cancelling(p)
            start_simulation()
            @test current_time() == 2.0
            @test_throws ArgumentError resume(p, out[])
        end
        @test RUN == ["1.0: snatched", "2.0: cancel gives true"]
        @test s.time_in_system.stats.n == 0
    end

    @testset "cancel an interrupted process that hasn't started" begin
        empty!(RUN)
        s = ProcessStats()
        out = Ref{Any}()
        @simulation begin
            p = leaver("early", s, () -> push!(RUN, "the body ran"))
            @schedule at 5.0 p
            @schedule at 1.0 snatch(p, out)
            @schedule at 2.0 cancelling(p)
            start_simulation()
            @test p.state === :terminated
            @test current_time() == 2.0
            @test_throws ArgumentError resume(p, out[])
        end
        @test RUN == ["1.0: snatched", "2.0: cancel gives true"]
        @test s.time_in_system.stats.n == 0
    end

    @testset "a process can cancel itself, clean up slowly, or refuse" begin
        empty!(RUN)
        @simulation begin
            @schedule at 1.0 leaver("me", nothing,
                                    () -> cancel(EventLoom.current_process()))
            t, b = tidier(), stubborn()
            @schedule at 0.0 t
            @schedule at 0.0 b
            @schedule at 2.0 cancelling(t)
            @schedule at 5.0 cancelling(b)
            @test isnothing(start_simulation())
        end
        @test RUN == ["1.0: me gets EventLoom.CancelProcess", "1.0: me cleans up",
                      "2.0: cancel gives true", "4.0: tidied",
                      "5.0: cancel gives true", "6.0: still here"]
    end

    @testset "a sender cancelled while its message is handled" begin
        # The adder accepts at 0 and replies at 1; the asker is cancelled at 0.5
        empty!(RUN)
        @simulation begin
            p = adder()
            a = asker(p)
            @schedule at 0.0 p
            @schedule at 0.0 a
            @schedule at 0.5 cancelling(a)
            start_simulation()
        end
        @test RUN == ["0.5: cancel gives true", "1.0: replied 5"]
    end

    @testset "a process that ends fails the messages it didn't accept" begin
        refused = "Process one_call(2.0) [terminated] has terminated, so it " *
                  "can't accept knock"
        empty!(RUN)
        @simulation begin
            p = one_call(2.0)
            @schedule at 0.0 p
            for i in 1:3
                @schedule at 1.0 careful(i, p)
            end
            start_simulation()
            @test isempty(EventLoom.waiting_processes())
        end
        @test RUN == ["1.0: 1 let in", "3.0: 2: $refused", "3.0: 3: $refused",
                      "4.0: 2 carries on", "4.0: 3 carries on"]
    end

    @testset "a sender that doesn't catch the error stops the run" begin
        err = try
            @simulation begin
                p = one_call(2.0)
                @schedule at 0.0 p
                @schedule at 1.0 knocks(p)
                @schedule at 1.0 knocks(p)
                start_simulation()
            end
            nothing
        catch e
            e.task.exception
        end
        @test err isa EventLoom.ProcessError && err.time == 3.0
        @test err.exception isa ArgumentError
    end

    @testset "cancelling a process fails the messages sent to it" begin
        # Before it starts, so that the message is in its queue
        empty!(RUN)
        @simulation begin
            p = one_call()
            @schedule at 5.0 p
            @schedule at 0.0 careful(1, p)
            @schedule at 1.0 cancelling(p)
            start_simulation()
        end
        @test length(RUN) == 3
        @test RUN[1] == "1.0: cancel gives true"
        @test startswith(RUN[2], "1.0: 1: ") && occursin("terminated", RUN[2])
        @test RUN[3] == "2.0: 1 carries on"

        # While it is handling the message
        empty!(RUN)
        @simulation begin
            p = slow_answer(false)
            @schedule at 0.0 p
            @schedule at 0.0 careful(1, p)
            @schedule at 1.0 cancelling(p)
            start_simulation()
        end
        @test length(RUN) == 3
        @test startswith(RUN[2], "1.0: 1: ")
        @test occursin("didn't finish answering knock", RUN[2])
        @test RUN[3] == "2.0: 1 carries on"
    end

    @testset "an error in an @accept body fails the message" begin
        empty!(RUN)
        @simulation begin
            p = slow_answer(true)
            @schedule at 0.0 p
            @schedule at 0.0 careful(1, p)
            start_simulation()
        end
        @test RUN[1] == "5.0: caught"
        @test occursin("didn't finish answering knock", RUN[2])
        @test sort(RUN[3:4]) == ["6.0: 1 carries on", "6.0: slow_answer ends"]
    end

    @testset "a sender cancelled just as its message fails" begin
        empty!(RUN)
        @simulation begin
            p = one_call()
            a = careful(1, p)
            @schedule at 5.0 p
            @schedule at 0.0 a
            @schedule at 1.0 Event("both", () -> (cancel(p); cancel(a)))
            start_simulation()
            @test a.state === :terminated
            @test current_time() == 1.0
        end
    end

    @testset "another task can't wait for the process that started it" begin
        r = Resource(1)
        p = plain()
        for (name, f) in (("work, hold and wait", () -> work(1.0)),
                          ("work, hold and wait", () -> hold(1.0)),
                          ("suspend", () -> EventLoom.suspend()),
                          ("request", () -> request(r)),
                          ("@send", () -> @send p knock()),
                          ("@accept", () -> @accept c knock()),
                          ("@select", () -> @select begin
                              @accept c knock()
                          end))
            empty!(RUN)
            @simulation begin
                q = delegates(f)
                @schedule at 1.0 q
                start_simulation()
                @test q.state === :terminated
            end
            @test RUN == ["1.0: $name must be called by the process itself, " *
                          "not by another task, such as one started with @async",
                          "2.0: carries on"]
        end
        @test r.allocated[] == 0 && isempty(p.queue)      # nothing was changed
    end

    @testset "a process can wait for real time and other tasks" begin
        empty!(RUN)
        @simulation begin
            @schedule at 1.0 sleeps_really()
            start_simulation()
        end
        @test RUN == ["1.0: slept", "1.0: fetched 2", "2.0: worked"]
    end

    @testset "@accept and @select outside a process explain the error" begin
        for (event, name) in ((accepts_in_event(), "@accept"),
                              (answers_in_event(), "@accept"),
                              (selects_in_event(), "@select"))
            err = try
                @simulation begin
                    @schedule at 0.0 event
                    start_simulation()
                end
            catch e
                e.task.exception
            end
            @test err isa ErrorException
            @test err.msg == "$name must be called within a process"
        end
    end

    @testset "a message with the wrong arguments fails in its sender" begin
        # The receiver isn't disturbed, and answers the next message
        empty!(RUN)
        @simulation begin
            p = adder()
            @schedule at 0.0 p
            @schedule at 1.0 tries(() -> @send p add(1))
            @schedule at 2.0 tries(() -> @send p add(2, 3))
            start_simulation()
            @test isempty(waiting_processes())
        end
        @test RUN == ["1.0: adder() accepts add(x, y), not add(1)",
                      "3.0: replied 5", "3.0: got 5"]

        # Also if the messages are queued before the receiver accepts
        empty!(RUN)
        @simulation begin
            p = adder()
            @schedule at 0.0 tries(() -> @send p add(1))
            @schedule at 0.0 tries(() -> @send p add(2, 3))
            @schedule at 0.0 tries(() -> @send p add(4, 5, 6))
            @schedule at 1.0 p
            start_simulation()
        end
        @test sort(RUN) == sort(["1.0: adder() accepts add(x, y), not add(1)",
            "2.0: replied 5", "2.0: got 5",
            "2.0: Process adder() [terminated] has terminated, so it can't " *
            "accept add"])

        # Types and slurped arguments count, and so does having no arguments
        empty!(RUN)
        @simulation begin
            p, q = typed(), plain()
            @schedule at 0.0 p
            @schedule at 0.0 q
            @schedule at 1.0 tries(() -> @send p twice("a"))
            @schedule at 2.0 tries(() -> @send p twice(3, 0, 0))
            @schedule at 3.0 tries(() -> @send q knock(1))
            @schedule at 4.0 tries(() -> @send q knock())
            start_simulation()
        end
        @test RUN == ["1.0: typed() accepts twice(x::Int, more...), not twice(a)",
                      "2.0: got 8", "3.0: plain() accepts knock(), not knock(1)",
                      "4.0: plain let in", "4.0: got nothing"]
    end

    @testset "@select chooses a branch by its arguments too" begin
        # put(1, 2) is for the second branch, which is closed at first, so it
        # waits. put() is for neither
        empty!(RUN)
        @simulation begin
            p = puts(false)
            @schedule at 0.0 p
            @schedule at 1.0 tries(() -> @send p put())
            @schedule at 2.0 tries(() -> @send p put(1, 2))
            @schedule at 3.0 tries(() -> @send p put(3))
            start_simulation()
            @test isempty(waiting_processes())
        end
        @test RUN[1] == "1.0: puts(false) accepts put(x) or put(x, y), not put()"
        @test sort(RUN[2:3]) == ["3.0: got \"one 3\"", "3.0: got \"two 1 2\""]
    end

    @testset "waiting_processes lists the processes that haven't ended" begin
        waiting(args...) = [(p.name, p.state)
                            for p in EventLoom.waiting_processes(args...)]
        sim = Simulation()
        seen = Ref{Any}()
        @simulation sim begin
            r = Resource(1)
            @schedule at 0.0 napper()
            @schedule at 1.0 one_call()
            @schedule at 2.0 holder(r)         # keeps its unit
            @schedule at 3.0 holder(r)
            @schedule at 3.5 Event("look", () -> (seen[] = waiting()))
            @schedule at 9.0 sleeper()         # hasn't started by 4.0
            start_simulation(until = 4.0)
            @test [w[2] for w in waiting()] == [:suspended, :accepting, :delayed]
            @test seen[] == waiting()
            start_simulation(until = 10.0)     # the sleeper is working
            @test waiting()[end] == ("sleeper()", :working)
            foreach(cancel, EventLoom.waiting_processes())
            start_simulation()
            @test isempty(waiting())
        end
        @test isempty(waiting(sim))            # also after the simulation
        @test_throws ErrorException EventLoom.waiting_processes()

        # The process that asks isn't waiting
        asked = Ref{Any}()
        @simulation begin
            @schedule at 0.0 sleeper()
            @schedule at 1.0 looker(asked)
            start_simulation()
        end
        @test [p.name for p in asked[]] == ["sleeper()"]
    end

    @testset "cancel between runs, and in another simulation" begin
        r = Resource(1)
        outer = Simulation()
        p = shopper(r, "p", 1.0)
        @simulation outer begin
            @schedule at 0.0 holder(r)
            @schedule at 0.0 p
            start_simulation(until = 4.0)
            @test r.wait.history.data == [0.0, 4.0]
            @test cancel(p)
            start_simulation()
            @test p.state === :terminated
            @test r.wait.history.data == [0.0]      # it was never served
            @test r.abandoned.history.data == [4.0]
            q = sleeper()
            @schedule in 1.0 q
            e = @simulation try cancel(q) catch err; err end
            @test e isa ArgumentError && occursin("another simulation", e.msg)
        end
    end

    @testset "a process gives up when its patience runs out" begin
        # a is served 0-4. b gives up at 3.5; c, who waits from 2, is served at
        # 4; d gives up too
        empty!(RUN)
        r = Resource(1)
        @simulation begin
            @schedule at 0.0 patient(r, "a", 3.0, 4.0)
            @schedule at 0.5 patient(r, "b", 3.0, 4.0)
            @schedule at 2.0 patient(r, "c", 3.0, 4.0)
            @schedule at 3.0 patient(r, "d", 1.5, 4.0)
            start_simulation()
            @test current_time() == 8.0
        end
        @test RUN == ["0.0: a starts", "3.5: b gives up", "4.0: a ends",
                      "4.0: c starts", "4.5: d gives up", "8.0: c ends"]
        @test r.wait.history.data == [0.0, 2.0]
        @test r.abandoned.history.data == [3.0, 1.5]
        @test (r.available.value, r.queue_length.value) == (1, 0)
        # A limit that isn't reached doesn't keep the run going
        r = Resource(1)
        @simulation begin
            @schedule at 0.0 patient(r, "a", 100.0, 2.0)
            @schedule at 0.0 patient(r, "b", 100.0, 2.0)
            start_simulation()
            @test current_time() == 4.0
            @test isempty(EventLoom.notices(EventLoom._sim().future_event_list))
        end
        @test r.queue_length.stats.n == 4.0
    end

    @testset "request returns whether it got the units" begin
        out = Ref{Any}()
        for (t, got, at) in ((0, false, 0.0), (2, false, 2.0), (6, true, 5.0),
                             (Inf, true, 5.0))
            r = Resource(1)
            @simulation begin
                @schedule at 0.0 shopper(r, "s", 5.0)
                @schedule at 0.0 asks(r, t, out)
                start_simulation()
            end
            @test out[] === got
            @test (got ? r.wait : r.abandoned).history.data[end] == at
            @test r.abandoned.stats.n == (got ? 0 : 1)
            @test r.allocated.value == (got ? 1 : 0)    # asks keeps it
        end
        # With no patience, it still takes a free unit, and never queues
        r = Resource(1)
        @simulation begin
            @schedule at 0.0 asks(r, 0, out)
            start_simulation()
            @test out[] === true
            @schedule now asks(r, 0, out)
            start_simulation()
            @test out[] === false
        end
        @test r.queue_length.stats.max == 0
    end

    @testset "units freed just as patience runs out are handed over" begin
        # b's patience and a's service both end at 5, whichever was scheduled
        # first. c's runs out then too, and it isn't served
        for first in ("a", "b")
            empty!(RUN)
            r = Resource(1)
            @simulation begin
                @schedule at 0.0 holder(r)
                first == "a" && @schedule at 5.0 freeit(r)
                @schedule at 1.0 patient(r, "b", 4.0, 1.0)
                @schedule at 2.0 patient(r, "c", 3.0, 1.0)
                first == "b" && @schedule at 3.0 EventLoom.Event("later",
                    () -> @schedule in 2.0 freeit(r))
                start_simulation()
            end
            @test RUN == ["0.0: holding", "5.0: freed by event", "5.0: b starts",
                          "5.0: c gives up", "6.0: b ends"]
        end
    end

    @testset "patience that runs out at the same time, in the order asked" begin
        empty!(RUN)
        r = Resource(1)
        @simulation begin
            @schedule at 0.0 shopper(r, "s", 9.0)
            for (name, t) in (("a", 4.0), ("b", 3.0), ("c", 2.0))
                @schedule at 5.0 - t patient(r, name, t, 1.0)
            end
            start_simulation()
        end
        @test RUN == ["0.0: s starts", "5.0: a gives up", "5.0: b gives up",
                      "5.0: c gives up", "9.0: s ends"]
    end

    @testset "patience with several units, priorities and interrupts" begin
        # When b, which needs both units, gives up, c can have the free one
        empty!(RUN)
        r = Resource(2)
        @simulation begin
            @schedule at 0.0 patient(r, "a", Inf, 10.0)
            @schedule at 1.0 patient(r, "b", 3.0, 1.0; n = 2, p = 1)
            @schedule at 2.0 patient(r, "c", 5.0, 1.0)
            start_simulation()
        end
        @test RUN == ["0.0: a starts", "4.0: b gives up", "4.0: c starts",
                      "5.0: c ends", "10.0: a ends"]
        # Interrupted at 1. Resumed at 2, b waits again, until 4; resumed at 4
        # or 5, it is too late, even if the unit is free
        for (back, busy, at) in ((2.0, 10.0, 4.0), (4.0, 10.0, 4.0), (5.0, 3.0, 5.0))
            empty!(RUN)
            r = Resource(1)
            out = Ref{Any}()
            @simulation begin
                b = patient(r, "b", 4.0, 1.0)
                @schedule at 0.0 patient(r, "a", Inf, busy)
                @schedule at 0.0 b
                @schedule at 1.0 snatch(b, out)
                # Looks past the old timer while b is interrupted
                @schedule at back EventLoom.Event("back", () -> resume(b, out[]))
                start_simulation(until = 1.5)
                start_simulation()
            end
            @test "$at: b gives up" in RUN
            @test r.abandoned.history.data == [at]
            @test r.queue_length.value == 0
        end
        # Resumed in time, with the unit free
        empty!(RUN)
        r = Resource(1)
        out = Ref{Any}()
        @simulation begin
            b = patient(r, "b", 4.0, 1.0)
            @schedule at 0.0 patient(r, "a", Inf, 2.0)
            @schedule at 0.0 b
            @schedule at 1.0 snatch(b, out)
            @schedule at 3.0 EventLoom.Event("back", () -> resume(b, out[]))
            start_simulation()
            @test current_time() == 4.0
        end
        @test "3.0: b starts" in RUN && r.abandoned.stats.n == 0
    end

    @testset "patience over several runs, and resets" begin
        empty!(RUN)
        r = Resource(1)
        @simulation begin
            @schedule at 0.0 holder(r)
            @schedule at 0.0 patient(r, "b", 5.0, 1.0)
            start_simulation(until = 3.0)
            @test r.wait.history.data == [0.0, 3.0]
            start_simulation(until = 5.0)
            @test RUN[end] == "5.0: b gives up"
            @test r.wait.history.data == [0.0]          # b is in abandoned
            @test r.abandoned.history.data == [5.0]
            reset_stats!(r)
            @test r.abandoned.stats.n == 0
        end
        @test isnothing(Resource(1; history = false).abandoned.history)
        @test isnothing(Resource().abandoned.stats)
    end

    @testset "the trace shows a process giving up" begin
        out = mktemp() do path, io
            redirect_stdout(io) do
                @simulation begin
                    current_trace!(true)
                    r = Resource(3, "cranes")
                    @schedule at 0.0 taker(r, "a", 3, 0, 9.0)
                    @schedule at 1.0 patient(r, "b", 2.0, 1.0; n = 2)
                    start_simulation()
                end
            end
            close(io)
            read(path, String)
        end
        @test occursin(r"    3\.000: Process patient\(.*\) \[delayed\] gave up on 2 units of Resource cranes\n",
                       out)
    end

    @testset "patience is checked" begin
        for t in (-1, NaN)
            e = try
                @simulation begin
                    @schedule at 0.0 asks(Resource(1), t, Ref{Any}())
                    start_simulation()
                end
            catch err
                err.task.exception.exception
            end
            @test e isa ArgumentError && occursin("patience", e.msg)
        end
    end

    @testset "Resource can skip its histories" begin
        r = Resource(1, "solo"; history = false)
        @simulation begin
            for name in ("a", "b")
                @schedule at 0.0 shopper(r, name, 2.0)
            end
            start_simulation()
        end
        @test (r.allocated.history, r.queue_length.history, r.wait.history) ==
              (nothing, nothing, nothing)
        @test r.allocated.stats.mean == 1.0          # statistics are still kept
        @test (r.wait.stats.n, r.wait.stats.mean) == (2, 1.0)
        @test_throws ArgumentError plot_history(r.wait)
        u = Resource(; history = false)
        @test (u.name, u.allocated.history) == ("resource", nothing)
        @test Resource(2).allocated.history isa EventLoom.History  # the default
    end

    @testset "a process allocates its queue and store only when used" begin
        p = idle()
        @test (getfield(p, :queue), getfield(p, :acceptors),
               getfield(p, :storage)) == (nothing, nothing, nothing)
        EventLoom.process_store!(p, :k, 1)
        @test EventLoom.process_store(p, :k) == 1
        @test p.queue isa Vector && isempty(p.queue)   # created when read
        @test p.queue === p.queue
    end

    @testset "interrupt takes a process out of a resource's queue" begin
        # a holds the unit from 0 to 10. b queues at 0, is interrupted at 2
        # and resumed at 4, which puts it back in the queue: it is served at
        # 10, and its wait counts from its first request
        empty!(RUN)
        r = Resource(1)
        out = Ref{Any}(nothing)
        b_state, qlen = @simulation begin
            @schedule at 0.0 shopper(r, "a", 10.0)
            b = shopper(r, "b", 2.0)
            @schedule at 0.0 b
            @schedule at 2.0 snatch(b, out)
            @schedule at 3.0 Event("look", () -> (out[] = (out[], b.state,
                                                          r.queue_length.value)))
            @schedule at 4.0 Event("back", () -> EventLoom.resume(b, out[][1]))
            start_simulation()
            out[][2:3]
        end
        @test (b_state, qlen) == (:interrupted, 0)
        @test RUN == ["0.0: a starts", "2.0: snatched", "10.0: a ends",
                      "10.0: b starts", "12.0: b ends"]
        @test (r.wait.stats.n, r.wait.stats.mean) == (2, 5.0)     # 0 and 10
        @test r.queue_length.stats.mean ≈ 8 / 12    # queued for [0, 2), [4, 10)

        # A process interrupted and never resumed is still waiting: the time it
        # has waited so far is recorded at the end of the run
        r = Resource(1)
        @simulation begin
            @schedule at 0.0 shopper(r, "a", 5.0)
            c = shopper(r, "c", 1.0)
            @schedule at 0.0 c
            @schedule at 1.0 snatch(c, Ref{Any}(nothing))
            start_simulation()
        end
        @test r.wait.history.data == [0.0, 5.0]
        @test (r.queue_length.value, length(r.queue)) == (0, 0)
    end

    @testset "continuing a run replaces the wait of an interrupted process" begin
        # b asks at 0 and is interrupted at 1. It is resumed at 8, when the
        # unit is free, so its full wait is 8
        r = Resource(1)
        out = Ref{Any}()
        @simulation begin
            @schedule at 0.0 shopper(r, "a", 5.0)
            b = shopper(r, "b", 1.0)
            @schedule at 0.0 b
            @schedule at 1.0 snatch(b, out)
            start_simulation(until = 3.0)
            @test r.wait.history.data == [0.0, 3.0]
            start_simulation(until = 4.0)
            @test r.wait.history.data == [0.0, 4.0]
            start_simulation(until = 8.0)
            resume(b, out[])
            start_simulation()
        end
        @test r.wait.history.data == [0.0, 8.0]
        @test r.abandoned.stats.n == 0
    end

    @testset "cancelling a process interrupted in a queue records its wait" begin
        for resumed in (false, true)
            r = Resource(1)
            out = Ref{Any}()
            @simulation begin
                @schedule at 0.0 shopper(r, "a", 10.0)
                b = shopper(r, "b", 1.0)
                @schedule at 1.0 b
                @schedule at 2.0 snatch(b, out)
                # Also if it has been resumed, but hasn't asked again yet
                @schedule at 4.0 Event("end", () -> begin
                    resumed && resume(b, out[])
                    cancel(b)
                end)
                start_simulation()
                @test b.state === :terminated
            end
            @test r.abandoned.history.data == [3.0]
            @test r.wait.history.data == [0.0]
        end
        # One interrupted while it has the unit isn't waiting for it
        r = Resource(1)
        @simulation begin
            b = shopper(r, "b", 5.0)
            @schedule at 0.0 b
            @schedule at 2.0 snatch(b, Ref{Any}())
            @schedule at 4.0 cancelling(b)
            start_simulation()
        end
        @test r.abandoned.stats.n == 0
        @test r.wait.history.data == [0.0]
    end

    @testset "a time of Inf never comes" begin
        empty!(RUN)
        v = Variable(2.0)
        @simulation begin
            p = forever()
            @schedule at 1.0 p
            @schedule at Inf ping(1)
            @schedule at 3.0 ping(2)
            start_simulation()
            @test current_time() == 3.0
            @test v.stats.mean == 2.0
            @test p.state === :working
            @test EventLoom.waiting_processes() == [p]
            start_simulation(until = 5.0)
            @test current_time() == 5.0
            # It can still be interrupted, or cancelled
            notice = interrupt(p)
            notice.time = 1.0
            resume(p, notice)
            start_simulation()
            @test current_time() == 6.0
        end
        @test RUN == ["3.0: ping 2", "6.0: forever wakes"]
    end

    @testset "resume needs the process's own notice" begin
        err = @simulation begin
            try
                EventLoom.resume(sleeper(), Notice(0.0, sleeper()))
            catch e
                e
            end
        end
        @test err isa ArgumentError
        @test occursin("can't resume it", err.msg)
    end

    @testset "an error in a process stops the run and names the process" begin
        empty!(RUN)
        out = mktemp() do path, io
            err = redirect_stdout(io) do
                try
                    @simulation begin
                        @schedule at 0.0 crasher()
                        @schedule at 5.0 ping(1)
                        start_simulation()
                    end
                    nothing
                catch e
                    e
                end
            end
            close(io)
            (err, read(path, String))
        end
        err, printed = out
        @test printed == ""                     # reported, not printed
        @test err isa TaskFailedException
        pe = err.task.exception
        @test pe isa EventLoom.ProcessError
        @test (pe.process.name, pe.time) == ("crasher()", 2.0)
        @test pe.exception == ErrorException("boom")
        @test pe.process.state === :terminated
        @test startswith(sprint(showerror, pe),
                         "ProcessError: process crasher() failed at time 2.0:\nboom")
        @test RUN == ["2.0: crashing"]          # the run stopped: no ping
    end

    @testset "an error in an event or process leaves the simulation stopped" begin
        for failing in (EventLoom.Event("bad", () -> error("boom")), crasher())
            empty!(RUN)
            sim = Simulation()
            @test_throws TaskFailedException @simulation sim begin
                @schedule at 1.0 failing
                @schedule at 5.0 ping(1)
                start_simulation()
            end
            @test !sim.running
            @test isnothing(sim.notice) && isnothing(sim.process)
            # The rest can still be run
            @simulation sim start_simulation()
            @test sim.time == 5.0
        end
    end

    @testset "start_simulation can't be called while it is running" begin
        for nested in (nested_start_event(), nested_start_process())
            empty!(RUN)
            sim = Simulation()
            err = try
                @simulation sim begin
                    @schedule at 1.0 nested
                    @schedule at 2.0 ping(1)
                    start_simulation(until = 1.5)
                end
                nothing
            catch e
                e.task.exception
            end
            # An error in a process is wrapped in a ProcessError
            err isa EventLoom.ProcessError && (err = err.exception)
            @test err isa ErrorException &&
                  occursin("already running", err.msg)
            @test isempty(RUN)
            @test sim.time == 1.0
            # The run has ended, so it can be continued
            @test !sim.running
            @simulation sim start_simulation()
            @test sim.time == 2.0
        end
    end

    @testset "start_simulation(until = t) ends the run at t" begin
        empty!(RUN)
        sim = Simulation()
        @simulation sim begin
            for t in (1.0, 2.0, 3.0)
                @schedule at t ping(t)
            end
            @test isnothing(start_simulation(until = 2))   # 2.0 is included
            @test current_time() == 2.0
            @test RUN == ["1.0: ping 1.0", "2.0: ping 2.0"]
            start_simulation(until = 2.5)
            @test current_time() == 2.5
            @schedule now ping("now")
            start_simulation(until = 2.5)                  # what is due now runs
            @test RUN[end] == "2.5: ping now"
            # Too early, or not a time: nothing changes
            @test_throws ArgumentError start_simulation(until = 2.0)
            @test_throws ArgumentError start_simulation(until = NaN)
            @test current_time() == 2.5
            start_simulation(until = 10.0)                 # runs out of events
            @test RUN[end] == "3.0: ping 3.0"
            @test current_time() == 10.0
            start_simulation(until = Inf)
            @test current_time() == 10.0
        end
        # A stop before then keeps its time and status
        @simulation begin
            @schedule at 1.0 halt(false)
            @test start_simulation(until = 5.0) === false
            @test current_time() == 1.0
        end
    end

    @testset "until skips interrupted processes" begin
        # The sleeper is due at 5, but is interrupted at 1, so nothing is due
        # before the ping at 8
        empty!(RUN)
        out = Ref{Any}()
        @simulation begin
            p = sleeper()
            @schedule at 0.0 p
            @schedule at 1.0 snatch(p, out)
            @schedule at 8.0 ping(8)
            start_simulation(until = 6.0)
            @test (RUN, current_time()) == (["1.0: snatched"], 6.0)
            EventLoom.resume(p, out[])
            start_simulation(until = 20.0)
        end
        @test RUN[2:end] == ["8.0: ping 8", "10.0: sleeper wakes"]
    end

    @testset "until covers the whole period in statistics and waits" begin
        r = Resource(1)
        @simulation begin
            @schedule at 0.0 holder(r)
            @schedule at 0.0 shopper(r, "b", 1.0)
            start_simulation(until = 4.0)
            @test r.allocated.stats.n == 4.0
            @test r.wait.history.data == [0.0, 4.0]
            start_simulation(until = 6.0)
            @test r.wait.history.data == [0.0, 6.0]
        end
    end

    @testset "reset_stats! starts a variable's data again" begin
        @simulation begin
            v = Variable(0.0; history = true)       # 0 to 5, then 10 to 10
            w = Variable{Float64}(data = :tally, history = true)
            n = Variable(3; data = :none)
            @schedule at 0.0 stepper(v)
            start_simulation(until = 7.0)
            w.value = 4.0
            old = v.stats
            @test reset_stats!(v) === v
            foreach(reset_stats!, (w, n))
            @test old.n == 7.0 && old.mean ≈ 20 / 7    # the old data is kept
            @test (v.value, w.value, n.value) == (10.0, 4.0, 3)
            @test (v.stats.n, v.stats.min, v.stats.max) == (0.0, 10.0, 10.0)
            @test w.stats.n == 0 && isempty(w.history.data)
            @test isnothing(n.stats) && isnothing(n.history)
            start_simulation(until = 10.0)
            v.value = 0.0
            start_simulation(until = 13.0)
            w.value = 2.0
            @test (v.stats.n, v.stats.mean, v.stats.min) == (6.0, 5.0, 0.0)
            @test v.history.data == [10.0, 0.0]
            @test v.history.durations == [3.0, 3.0]
            @test (w.stats.n, w.stats.mean, w.stats.min) == (1, 2.0, 2.0)
        end
    end

    @testset "reset_stats! on a resource keeps its units and queue" begin
        # a holds the unit to 10, and b waits for it, over a reset at 4
        for history in (true, false), reset in (reset_stats!, r -> reset_stats!(r.wait))
            r = Resource(1; history)
            @simulation begin
                @schedule at 0.0 shopper(r, "a", 10.0)
                @schedule at 0.0 shopper(r, "b", 1.0)
                start_simulation(until = 4.0)
                reset(r)
                @test r.wait.stats.n == 0
                @test (r.allocated.value, r.queue_length.value) == (1, 1)
                start_simulation(until = 7.0)
                @test (r.wait.stats.n, r.wait.stats.mean) == (1, 7.0)
                start_simulation(until = 20.0)
            end
            @test (r.wait.stats.n, r.wait.stats.mean) == (1, 10.0)
            history && @test r.wait.history.data == [10.0]
        end
        r = Resource(1)
        @simulation begin
            @schedule at 0.0 shopper(r, "a", 10.0)
            @schedule at 5.0 EventLoom.Event("reset", () -> reset_stats!(r))
            start_simulation(until = 15.0)
        end
        @test (r.allocated.stats.n, r.allocated.stats.mean) == (10.0, 0.5)
        @test (r.available.stats.n, r.queue_length.stats.n) == (10.0, 10.0)
        # A unit given by hand between the reset and the next run
        r = Resource(1)
        @simulation begin
            @schedule at 0.0 holder(r)
            @schedule at 0.0 shopper(r, "b", 1.0)
            start_simulation(until = 4.0)
            reset_stats!(r)
            release(r)
            start_simulation(until = 6.0)
        end
        @test r.wait.history.data == [4.0]
        u = Resource()
        @test reset_stats!(u) === u
    end

    @testset "reset_stats! keeps the wait of an interrupted process" begin
        # p waits from 1, is interrupted from 2 to 4, and is served at 6
        r = Resource(1)
        notice = Ref{Any}(nothing)
        @simulation begin
            p = shopper(r, "p", 1.0)
            @schedule at 0.0 shopper(r, "s", 6.0)
            @schedule at 1.0 p
            @schedule at 2.0 snatch(p, notice)
            @schedule at 3.0 Event("reset", () -> reset_stats!(r))
            @schedule at 4.0 Event("resume", () -> resume(p, notice[]))
            start_simulation()
        end
        @test r.wait.history.data == [5.0]
    end

    @testset "reset_stats! on a queue keeps its items" begin
        q = Queue{Int}()
        EventLoom.enqueue!(q, 1)
        @test reset_stats!(q) === q
        @test (length(q), q.n.value, q.n.stats.min) == (1, 1, 1)
    end

    @testset "outside a simulation, the error says so" begin
        @test EventLoom.current_simulation() === nothing
        err = try current_time() catch e; e end
        @test err == ErrorException("no simulation is running: run this " *
                                    "within @simulation")
        @test isconst(EventLoom, :CURRENT_SIMULATION)
    end

    @testset "Resource refuses to release more than allocated" begin
        r = Resource(1)
        out = Ref{Any}(nothing)
        @simulation begin
            @schedule at 0.0 overrelease(r, out)
            start_simulation()
        end
        @test out[] isa ArgumentError
        @test occursin("no allocated units", out[].msg)
        @test (r.available.value, r.allocated.value) == (1, 0)
    end

    @testset "Resource can be released by an event" begin
        empty!(RUN)
        r = Resource(1)
        @simulation begin
            @schedule at 0.0 holder(r)
            @schedule at 1.0 freeit(r)
            start_simulation()
        end
        @test RUN == ["0.0: holding", "1.0: freed by event"]
        @test (r.available.value, r.allocated.value) == (1, 0)
    end

    @testset "request outside a process explains the error" begin
        err = @simulation begin
            try
                EventLoom.request(Resource(1))
            catch e
                e
            end
        end
        @test err == ErrorException("request must be called within a process")
    end

    @testset "queues keep their count right" begin
        q = Queue{Int}()
        EventLoom.enqueue!(q, 1)
        EventLoom.add!(q, 2)                 # add! counts too
        @test (length(q), q.n.value) == (2, 2)
        @test EventLoom.dequeue!(q) == 1     # first in, first out
        @test_throws ArgumentError EventLoom.remove!(q, 99)
        @test (length(q), q.n.value) == (1, 1)   # unchanged by the error
        EventLoom.remove!(q, 2)
        @test (length(q), q.n.value) == (0, 0)
        @test_throws ArgumentError EventLoom.dequeue!(q)
        @test q.n.value == 0                 # not -1
        s = LifoQueue{Int}()
        EventLoom.enqueue!(s, 1)
        EventLoom.enqueue!(s, 2)
        @test EventLoom.dequeue!(s) == 2     # last in, first out
        EventLoom.dequeue!(s)
        @test_throws ArgumentError EventLoom.dequeue!(s)
        @test s.n.value == 0
    end

    @testset "Resource needs at least one unit" begin
        @test_throws ArgumentError Resource(0)
        @test_throws ArgumentError Resource(-1, "tellers")
        @test Resource(1).units == 1
        @test Resource("unlimited").units == typemax(Int64)
    end

    @testset "first is the next item out, and enqueue! returns the queue" begin
        q = Queue{Int}()
        s = LifoQueue{Int}()
        for x in 1:3
            @test EventLoom.enqueue!(q, x) === q
            @test EventLoom.enqueue!(s, x) === s
        end
        @test (first(q), last(q)) == (1, 3)
        @test (first(s), last(s)) == (3, 1)
        @test first(q) == EventLoom.dequeue!(q)
        @test first(s) == EventLoom.dequeue!(s)
        EventLoom.remove!(s, 1)                  # from anywhere in a LIFO too
        @test (collect(s.data), s.n.value) == ([2], 1)
    end

    @testset "queues can skip keeping a history" begin
        @test Queue{Int}().n.history !== nothing
        @test Queue{Int}(history = false).n.history === nothing
        @test Queue(history = false).n.history === nothing
        @test Queue().n.history !== nothing
        @test LifoQueue().n.history !== nothing
        @test EventLoom.PriorityQueue().n.history !== nothing
        @test LifoQueue{Int}(history = false).n.history === nothing
        @test FifoQueue{Int}(history = false).n.stats !== nothing
    end

    @testset "remove! takes the next one out of two that are the same" begin
        for Q in (Queue, LifoQueue, EventLoom.PriorityQueue)
            q = Q{Int}()
            foreach(x -> EventLoom.enqueue!(q, x), (1, 2, 1))
            EventLoom.remove!(q, 1)
            @test q.data == [2, 1]
        end
    end

    @testset "PriorityQueue gives the highest priority first" begin
        PQ, enqueue!, dequeue! = EventLoom.PriorityQueue, EventLoom.enqueue!,
                                 EventLoom.dequeue!
        q = PQ{String}()
        @test enqueue!(q, "a") === q                # priority 0
        enqueue!(q, "b"; priority = 2)
        enqueue!(q, "c"; priority = -1)
        EventLoom.add!(q, "d"; priority = 2)        # ties go in order of arrival
        enqueue!(q, "e"; priority = 0.5)
        enqueue!(q, "f"; priority = -0.0)           # ties with 0
        enqueue!(q, "g")
        @test (first(q), last(q), length(q), q.n.value) == ("b", "c", 7, 7)
        EventLoom.remove!(q, "e")
        @test_throws ArgumentError EventLoom.remove!(q, "z")
        @test_throws ArgumentError enqueue!(q, "z"; priority = NaN)
        @test (length(q), q.n.value) == (6, 6)      # unchanged by the errors
        # e's priority went with it, so a new item still lands in its place
        enqueue!(q, "h"; priority = 1)
        @test [dequeue!(q) for _ in 1:7] == ["b", "d", "h", "a", "f", "g", "c"]
        @test_throws ArgumentError dequeue!(q)
        @test isempty(q) && isempty(q.priorities) && q.n.value == 0
        @test PQ() isa PQ{Any}
        @test PQ{Int}(history = false).n.history === nothing
        # The same order as a stable sort
        rng = MersenneTwister(1)
        items = [(i, rand(rng, 1:5)) for i in 1:200]
        q = PQ{Tuple{Int, Int}}()
        foreach(item -> enqueue!(q, item; priority = item[2]), items)
        @test [dequeue!(q) for _ in items] == sort(items; by = last, rev = true)
        # Its length is weighted by time
        q = PQ{Int}()
        @simulation begin
            @schedule at 0.0 EventLoom.Event("in", () -> enqueue!(q, 1))
            @schedule at 3.0 EventLoom.Event("out", () -> dequeue!(q))
            start_simulation(until = 4.0)
        end
        @test q.n.stats.mean == 0.75
    end

    @testset "queues convert items, as other collections do" begin
        enqueue!, remove! = EventLoom.enqueue!, EventLoom.remove!
        for Q in (Queue, LifoQueue, EventLoom.PriorityQueue)
            q = Q{Float64}()
            enqueue!(q, 1)
            EventLoom.add!(q, 2)
            @test sort(q.data) == [1.0, 2.0]
            remove!(q, 1)
            @test q.data == [2.0]
            @test q.n[] == 1
            @test_throws MethodError enqueue!(q, "x")
            @test q.n[] == 1                    # unchanged by the error
        end
        q = EventLoom.PriorityQueue{String}()
        enqueue!(q, SubString("Bob", 1))
        enqueue!(q, SubString("Cy", 1); priority = 1)
        @test q.data == ["Cy", "Bob"]
    end

    @testset "queues can be looped over, the next item out first" begin
        for (Q, out) in ((Queue, [1, 2, 3]), (LifoQueue, [3, 2, 1]),
                         (EventLoom.PriorityQueue, [1, 2, 3]))
            q = Q{Int}()
            @test collect(q) == Int[]
            foreach(i -> EventLoom.enqueue!(q, i), 1:3)
            @test [x for x in q] == out
            @test collect(q) isa Vector{Int}
            @test 2 in q
            @test !(4 in q)
            @test count(isodd, q) == 2
            @test length(q) == 3                # still there
        end
    end

    @testset "queue constructors and FifoQueue" begin
        @test Queue() isa Queue{Any}
        @test LifoQueue() isa LifoQueue{Any}
        @test isconst(EventLoom, :FifoQueue)
        @test FifoQueue === Queue
        @test FifoQueue{Int}() isa Queue{Int}
    end

    @testset "exports" begin
        expected = Set(Symbol.([
            "@event", "@activity", "@process", "@schedule", "@simulation",
            "@with_resource", "Event", "Activity", "Process", "Simulation",
            "start_simulation", "stop_simulation", "current_time",
            "current_trace", "current_trace!",
            "work", "hold", "suspend", "interrupt", "resume", "cancel",
            "@work_continuously", "integration!", "monitor!",
            "@send", "@accept", "@select",
            "waiting_processes", "waiting_activities",
            "Resource", "request", "release",
            "Variable", "Var", "ActivityStats", "ProcessStats", "increment!", "decrement!",
            "print_stats", "reset_stats!",
            "plot_history", "history_data",
            "greet", "seed"]))
        exported = Set(filter(!=(:EventLoom), names(EventLoom)))
        @test exported == expected

        # A fresh module that uses EventLoom (and, implicitly, Base) sees every
        # exported name unambiguously, and Base's wait and schedule unchanged
        m = Module(:ExportCheck)
        Core.eval(m, :(using EventLoom))
        for name in expected
            @test Core.eval(m, name) === getfield(EventLoom, name)
        end
        @test Core.eval(m, :wait) === Base.wait
        @test Core.eval(m, :schedule) === Base.schedule
        # EventLoom.wait is its own function: Base's wait gets no new methods
        @test EventLoom.wait !== Base.wait
        @test all(meth -> meth.module !== EventLoom, methods(Base.wait))
        @test !isdefined(m, :mean)           # left to Statistics.jl
    end

    @testset "plot_history without Plots explains how to enable it" begin
        # Plots is loaded only at the end of this file
        @test Base.get_extension(EventLoom, :EventLoomPlotsExt) === nothing
        v = Variable(1.0; history = true)
        err = try
            plot_history(v)
        catch e
            e
        end
        @test err isa ErrorException
        @test occursin("using Plots", err.msg)
        # A variable with no history says so, with or without Plots
        err = try plot_history(Variable(1.0)) catch e; e end
        @test err isa ArgumentError
        @test occursin("history = true", err.msg)
    end

    @testset "history_data gives a history's times and values" begin
        level = Variable(0; history = true)
        @simulation begin
            @event set_level(x) begin
                level[] = x
            end
            @schedule at 1.0 set_level(3)
            @schedule at 1.0 set_level(4)       # replaces 3 at once: not kept
            @schedule at 2.5 set_level(1)
            start_simulation(until = 4.0)
        end
        h = history_data(level)
        @test h.times == [0.0, 1.0, 2.5, 4.0]   # the last value again at the end
        @test h.values == [0, 4, 1, 1]
        @test history_data(level.history) == h
        # A copy: changing it doesn't change the variable
        h.values[1] = 99
        @test history_data(level).values[1] == 0

        waits = Variable{Float64}(; data = :tally, history = true)
        for w in (2.0, 5.0)
            waits[] = w
        end
        t = history_data(waits)
        @test t.values == [2.0, 5.0]
        @test !hasproperty(t, :times)

        err = try history_data(Variable(1.0)) catch e; e end
        @test err isa ArgumentError
        @test occursin("history = true", err.msg)
    end

    @testset "@send and @accept pass messages and responses" begin
        empty!(RUN)
        @simulation begin
            a = adder()
            @schedule at 0.0 a
            @schedule at 0.0 asker(a)
            start_simulation()
        end
        @test RUN == ["1.0: replied 5", "1.0: got 5"]   # after the body's work

        empty!(RUN)
        out = Ref{Any}(nothing)
        states = Ref{Any}(nothing)
        k = @simulation begin
            d = doorman(out)
            k = knocker(d, 2.0)
            @schedule at 0.0 d
            @schedule at 0.0 k
            @schedule at 1.0 Event("look", () -> (states[] = (d.state, k.state)))
            start_simulation()
            k
        end
        @test states[] == (:accepting, :working)   # d waits for a message
        @test out[] === k                          # @accept's value is the caller
        @test RUN == ["2.0: let in", "2.0: knocked, got nothing"]
    end

    @testset "return in an @accept body ends only the body" begin
        log = []
        @simulation begin
            s = @schedule now sign_server(log)
            @schedule at 1.0 asks_sign(s, 3, log)
            @schedule at 2.0 asks_sign(s, -3, log)
            start_simulation()
            @test s.state === :terminated
        end
        @test log == ["took positive", "positive", "took other", "other"]
    end

    @testset "a message waits until the receiver accepts it" begin
        # Sent while the receiver works: it is accepted when the work is done
        empty!(RUN)
        @simulation begin
            b = busyman()
            @schedule at 0.0 b
            @schedule at 0.0 knocker(b, 1.0)
            start_simulation()
        end
        @test RUN == ["10.0: busy done", "10.0: busy let in",
                      "10.0: knocked, got nothing"]

        # A suspended receiver isn't woken by a message, only by its wake-up
        empty!(RUN)
        @simulation begin
            n = napper()
            @schedule at 0.0 n
            @schedule at 0.0 knocker(n, 1.0)
            @schedule at 5.0 Event("wake", () -> @schedule now n)
            start_simulation()
        end
        @test RUN == ["5.0: napper wakes", "5.0: napper let in",
                      "5.0: knocked, got nothing"]

        # A message with another name doesn't wake the receiver, and stays
        # queued for a later @accept
        empty!(RUN)
        state = Ref{Any}(nothing)
        @simulation begin
            p = picky()
            @schedule at 0.0 p
            @schedule at 0.0 messenger(p, 1.0, :first)
            @schedule at 0.0 messenger(p, 2.0, :second)
            @schedule at 1.5 Event("look", () -> (state[] = p.state))
            start_simulation()
        end
        @test state[] === :accepting
        @test RUN == ["2.0: got second", "2.0: got first",
                      "2.0: first accepted", "2.0: second accepted"]

        # Messages are accepted in the order they were sent
        empty!(RUN)
        @simulation begin
            g = greeter(3)
            @schedule at 0.0 g
            @schedule at 0.0 visitor(g, "c", 3.0)
            @schedule at 0.0 visitor(g, "a", 1.0)
            @schedule at 0.0 visitor(g, "b", 2.0)
            start_simulation()
        end
        @test RUN == ["5.0: greets a", "5.0: greets b", "5.0: greets c"]
    end

    @testset "@select accepts the messages of its open branches" begin
        # A store with room for 2: put waits while it is full, and take while
        # it is empty
        log = []
        @simulation begin
            s = @schedule at 0.0 selector(2, log)
            @schedule at 1.0 taking(s, 1, 1.0, log)
            @schedule at 2.0 putting(s, 1:4, log)
            @schedule at 5.0 taking(s, 4, 1.0, log)
            start_simulation()
            @test s.state === :accepting                # the last take waits
            @test [m.name for m in s.queue] == [:take]
        end
        # It accepts a put and a take in a row, and the second sender goes first
        @test log == [(2.0, :took, 1), (2.0, :put, 1, 1), (2.0, :put, 2, 1),
                      (2.0, :put, 3, 2), (5.0, :put, 4, 2), (5.0, :took, 2),
                      (6.0, :took, 3), (7.0, :took, 4)]
    end

    @testset "@select takes the message sent first, and runs its branch" begin
        # Both branches are open when it gets to them at 5; b was sent first.
        # A message no open branch accepts stays queued. Then the process goes
        # on: break leaves the loop, and return would end the process
        log = []
        s = nothing
        @simulation begin
            s = @schedule at 0.0 chooser(log)
            @schedule at 1.0 Event("close", () -> (@schedule now sending(s, :close, log)))
            @schedule at 2.0 sending(s, :b, log)
            @schedule at 3.0 sending(s, :a, log)
            start_simulation()
        end
        @test s.state === :terminated
        @test log == ["b", "value b", "sent b", "a", "value a", "sent a",
                      "closed", "sent close"]
    end

    @testset "@select is interrupted and cancelled as @accept is" begin
        log = []
        note_ = Ref{Any}(nothing)
        @simulation begin
            s = @schedule at 0.0 selector(2, log)
            @schedule at 1.0 snatch(s, note_)
            @schedule at 2.0 putting(s, 1:1, log)
            @schedule at 3.0 Event("back", () -> EventLoom.resume(s, note_[]))
            @schedule at 4.0 Event("cancel", () -> cancel(s))
            start_simulation()
            @test s.state === :terminated
        end
        @test log == [(3.0, :put, 1, 1)]
    end

    @testset "@select explains its errors" begin
        failure(open) = try
            @simulation begin
                @schedule at 0.0 one_branch(open)
                start_simulation()
            end
            nothing
        catch e
            e.task.exception.exception
        end
        @test occursin("no @when condition is true", failure(false).msg)
        @test failure(1) isa ArgumentError
        @test_throws ArgumentError @macroexpand @select begin end
        @test_throws ArgumentError @macroexpand @select begin
            x = 1
        end
        @test_throws ArgumentError @macroexpand @select begin
            @when true begin end
        end
        @test_throws ArgumentError @macroexpand @select begin
            @when true
        end
        @test_throws ArgumentError @macroexpand @select begin
            @accept c notacall
        end
        # A line after an @accept needs a block around both
        err = try
            @macroexpand @select begin
                @accept c ping()
                x = 1
            end
        catch e
            e
        end
        @test err isa ArgumentError
        @test occursin("given x = 1. A branch of several lines needs a begin",
                       err.msg)
        # The macros can also be called by their full names
        @test (@macroexpand @select begin
            EventLoom.@accept c ping()
        end) isa Expr
    end

    @testset "@else in waits for a message until then" begin
        # A ping at 1, before the deadline at 3; then none, so the second
        # @select gives up at 1 + 3
        log = []
        @simulation begin
            s = @schedule at 0.0 ping_or_in(2, 3.0, log)
            @schedule at 1.0 pinging(s)
            start_simulation()
            @test current_time() == 4.0
        end
        @test log == [(1.0, "pinged"), (4.0, "timed out")]

        # Once a message is taken, the deadline doesn't keep the run going
        log = []
        @simulation begin
            s = @schedule at 0.0 ping_or_in(1, 10.0, log)
            @schedule at 1.0 pinging(s)
            start_simulation()
            @test current_time() == 1.0
        end
        @test log == [(1.0, "pinged")]

        # Messages that no branch accepts stay queued after it gives up, until
        # the process ends and they fail
        log = []
        queued = Ref{Any}(nothing)
        empty!(RUN)
        @simulation begin
            s = @schedule at 0.0 ping_or_in(2, 2.0, log)
            @schedule at 1.0 tries(() -> @send s other())
            @schedule at 3.0 Event("look", () -> (queued[] = [m.name for m in s.queue]))
            start_simulation()
        end
        @test queued[] == [:other]
        @test log == [(2.0, "timed out"), (4.0, "timed out")]
        @test length(RUN) == 1 && occursin("can't accept other", RUN[1])
    end

    @testset "@else takes a message sent at the deadline" begin
        # The sender is scheduled after the deadline's timer, for the same time
        log = []
        @simulation begin
            s = @schedule at 0.0 ping_or_in(1, 2.0, log)
            @schedule at 1.0 Event("later", () -> (@schedule at 2.0 pinging(s)))
            start_simulation()
        end
        @test log == [(2.0, "pinged")]
    end

    @testset "@else now takes a message already queued, or doesn't wait" begin
        log = []
        @simulation begin
            s = @schedule at 0.0 ping_or_now(1.0, log)
            @schedule at 0.0 pinging(s)                 # queued before 1
            start_simulation()
        end
        @test log == [(1.0, "pinged")]

        log = []
        empty!(RUN)
        @simulation begin
            s = @schedule at 0.0 ping_or_now(1.0, log)
            @schedule at 2.0 tries(() -> @send s ping())    # too late
            start_simulation()
            @test s.state === :terminated
        end
        @test log == [(1.0, "nothing")]
        @test length(RUN) == 1 && occursin("can't accept ping", RUN[1])
    end

    @testset "@else at waits until that time" begin
        log = []
        @simulation begin
            @schedule at 0.0 ping_or_at(5.0, log)
            start_simulation()
        end
        @test log == [(5.0, "timed out")]

        # At the current time, it is like now
        log = []
        @simulation begin
            @schedule at 2.0 ping_or_at(2.0, log)
            start_simulation()
        end
        @test log == [(2.0, "timed out")]
    end

    @testset "@else with no open branch waits until the deadline" begin
        log = []
        queued = Ref{Any}(nothing)
        empty!(RUN)
        @simulation begin
            s = @schedule at 0.0 closed_or_in(2.0, log)
            @schedule at 1.0 tries(() -> @send s ping())    # its branch is closed
            @schedule at 1.5 Event("look", () -> (queued[] = [m.name for m in s.queue]))
            start_simulation()
        end
        @test queued[] == [:ping]
        @test log == [(2.0, "held")]
        @test length(RUN) == 1 && occursin("can't accept ping", RUN[1])
    end

    @testset "@else keeps its deadline when interrupted" begin
        # Interrupted at 1 and resumed at 3: it waits until its deadline, 5
        log = []
        note_ = Ref{Any}(nothing)
        @simulation begin
            s = @schedule at 0.0 ping_or_in(1, 5.0, log)
            @schedule at 1.0 snatch(s, note_)
            @schedule at 3.0 Event("back", () -> EventLoom.resume(s, note_[]))
            start_simulation()
        end
        @test log == [(5.0, "timed out")]

        # Still interrupted at the deadline: it gives up when resumed, at 7,
        # unless a message is waiting then
        log = []
        state = Ref{Any}(nothing)
        @simulation begin
            s = @schedule at 0.0 ping_or_in(1, 5.0, log)
            @schedule at 1.0 snatch(s, note_)
            @schedule at 6.0 Event("look", () -> (state[] = s.state))
            @schedule at 7.0 Event("back", () -> EventLoom.resume(s, note_[]))
            start_simulation()
        end
        @test state[] === :interrupted
        @test log == [(7.0, "timed out")]

        log = []
        @simulation begin
            s = @schedule at 0.0 ping_or_in(1, 5.0, log)
            @schedule at 1.0 snatch(s, note_)
            @schedule at 2.0 pinging(s)
            @schedule at 7.0 Event("back", () -> EventLoom.resume(s, note_[]))
            start_simulation()
        end
        @test log == [(7.0, "pinged")]
    end

    @testset "@else's deadline doesn't keep a cancelled process's run going" begin
        log = []
        @simulation begin
            s = @schedule at 0.0 ping_or_in(1, 10.0, log)
            @schedule at 1.0 Event("cancel", () -> cancel(s))
            start_simulation()
            @test current_time() == 1.0
            @test s.state === :terminated
        end
        @test isempty(log)
    end

    @testset "@else explains its errors" begin
        failure(process) = try
            @simulation begin
                @schedule at 1.0 process
                start_simulation()
            end
            nothing
        catch e
            e.task.exception.exception
        end
        @test failure(ping_or_at(0.5, [])) isa ArgumentError     # in the past
        @test failure(ping_or_in(1, -1.0, [])) isa ArgumentError
        @test failure(ping_or_in(1, NaN, [])) isa ArgumentError
        # It must be last, once, with a time and a block
        @test_throws ArgumentError @macroexpand @select begin
            @else now begin end
            @accept c ping()
        end
        @test_throws ArgumentError @macroexpand @select begin
            @accept c ping()
            @else now begin end
            @else now begin end
        end
        @test_throws ArgumentError @macroexpand @select begin
            @accept c ping()
            @else soon begin end
        end
        @test_throws ArgumentError @macroexpand @select begin
            @accept c ping()
            @else in begin end
        end
        @test_throws ArgumentError @macroexpand @select begin
            @accept c ping()
            @else in 1.0
        end
        # @else alone isn't enough: that would only be a hold
        @test_throws ArgumentError @macroexpand @select begin
            @else in 1.0 begin end
        end
    end

    @testset "@select with @send and @else waits for an accept until then" begin
        # Accepted at 1, before the deadline at 3
        log = []
        @simulation begin
            s = @schedule at 0.0 pong_after(1.0, 0.0)
            @schedule at 0.0 ping_within(s, 3.0, log)
            start_simulation()
            # The deadline doesn't keep the run going
            @test current_time() == 1.0
        end
        @test log == [(1.0, "answered pong")]

        # Not accepted by 3: the sender gives up, and its message is taken back
        log = []
        queued = Ref{Any}(nothing)
        @simulation begin
            s = @schedule at 0.0 pong_after(5.0, 0.0)
            @schedule at 0.0 ping_within(s, 3.0, log)
            @schedule at 4.0 Event("look", () -> (queued[] = copy(s.queue)))
            start_simulation()
            @test s.state === :accepting
        end
        @test log == [(3.0, "gave up")]
        @test queued[] == []

        # Accepted at the deadline itself: answered
        log = []
        @simulation begin
            s = @schedule at 0.0 pong_after(3.0, 0.0)
            @schedule at 0.0 ping_within(s, 3.0, log)
            start_simulation()
        end
        @test log == [(3.0, "answered pong")]

        # Once accepted, the sender waits for the answer, past its deadline
        log = []
        @simulation begin
            s = @schedule at 0.0 pong_after(1.0, 10.0)
            @schedule at 0.0 ping_within(s, 3.0, log)
            start_simulation()
        end
        @test log == [(11.0, "answered pong")]
    end

    @testset "@send with @else now sends only to a process that is ready" begin
        log = []
        @simulation begin
            s = @schedule at 0.0 pong_after(0.0, 1.0)   # waiting in @accept
            @schedule at 0.5 ping_or_not(s, log)
            start_simulation()
        end
        @test log == [(1.5, "pong")]

        log = []
        @simulation begin
            s = @schedule at 0.0 pong_after(1.0, 1.0)   # working until 1
            @schedule at 0.5 ping_or_not(s, log)
            start_simulation()
            @test isempty(s.queue)
        end
        @test log == [(0.5, "not ready")]
    end

    @testset "@send with @else still fails if the callee ends" begin
        empty!(RUN)
        @simulation begin
            s = @schedule at 0.0 sleeper()          # ends at 5
            @schedule at 0.0 tries(() -> @select begin
                @send s ping()
                @else in 10.0 begin "gave up" end
            end)
            start_simulation()
            @test current_time() == 5.0
        end
        @test RUN[1] == "5.0: sleeper wakes"
        @test length(RUN) == 2 && occursin("can't accept ping", RUN[2])
    end

    @testset "@send's deadline doesn't keep a cancelled sender's run going" begin
        log = []
        @simulation begin
            s = @schedule at 0.0 pong_after(20.0, 0.0)
            p = @schedule at 0.0 ping_within(s, 10.0, log)
            @schedule at 1.0 Event("cancel", () -> cancel(p))
            @schedule at 2.0 Event("stop s", () -> cancel(s))
            start_simulation()
            @test current_time() == 2.0
        end
        @test isempty(log)
    end

    @testset "a process whose arguments hold it can be printed" begin
        ring = Process[]
        append!(ring, [peer(i, ring) for i in 1:50])
        text = sprint(show, ring[1])
        @test startswith(text, "Process peer(1, ")
        @test endswith(text, "[created]")
        @test length(text) < 100

        holder = Holder(nothing)
        holder.process = held(holder)
        @test startswith(holder.process.name, "held(")

        # An argument's own arguments are still shown
        @test peer(1, peer(2, 3)).name == "peer(1, Process peer(2, 3) [created])"
        # Only those inside it are left out
        @test occursin("peer(…)", peer(1, peer(2, peer(3, 4))).name)

        # The error of such a process is reported, not hidden
        bad = Process[]
        push!(bad, peer(0, bad))
        err = try
            @simulation begin
                @schedule at 0.0 bad[1]
                start_simulation()
            end
        catch e
            e.task.exception
        end
        @test err isa EventLoom.ProcessError
        @test occursin("peer failed", sprint(showerror, err))
    end

    @testset "@else now and in 0, when the other comes later at that time" begin
        # An @accept gives up at once, before the sender gets there
        for d in (0.0, 1.0)
            log = []
            empty!(RUN)
            @simulation begin
                s = @schedule at 0.0 ping_or_in(1, d, log)
                @schedule at d tries(() -> @send s ping())
                start_simulation()
            end
            @test log == [(d, d == 0.0 ? "timed out" : "pinged")]
        end

        # A @send gives up only once nothing else is due then
        log = []
        @simulation begin
            s = pong_after(0.0, 0.0)
            @schedule at 1.0 ping_or_not(s, log)
            @schedule at 1.0 s
            start_simulation()
        end
        @test log == [(1.0, "pong")]
    end

    @testset "@select with @send explains its errors" begin
        message = try
            @macroexpand @select begin
                work(1.0)
            end
        catch e
            sprint(showerror, e)
        end
        @test occursin("@accept or @send", message)
        # One @send branch, without @when or @accept branches
        @test_throws ArgumentError @macroexpand @select begin
            @send s ping()
            @accept c ping()
        end
        @test_throws ArgumentError @macroexpand @select begin
            @send s ping()
            @send t ping()
            @else now begin end
        end
        @test_throws ArgumentError @macroexpand @select begin
            @when true begin
                @send s ping()
            end
            @else now begin end
        end
        @test_throws ArgumentError @macroexpand @select begin
            begin
                x = @send s
            end
            @else now begin end
        end
    end

    @testset "a process waiting for a reply can't be interrupted" begin
        # p accepts s's message at 0 and answers at 5
        empty!(RUN)
        err = Ref{Any}(nothing)
        @simulation begin
            p = slow_answer(false)
            s = careful("s", p)
            @schedule at 0.0 p
            @schedule at 0.0 s
            @schedule at 2.0 Event("try", () ->
                (err[] = try interrupt(s) catch e; e end))
            start_simulation()
        end
        @test err[] isa ArgumentError
        @test occursin("can't be interrupted", err[].msg)
        @test RUN == ["5.0: s let in", "6.0: slow_answer ends"]     # unaffected
    end

    @testset "interrupt takes a process out of an @accept wait" begin
        # Interrupted at 1, sent a message at 2 that waits in its queue, and
        # resumed at 3, when it takes the message at once
        empty!(RUN)
        out = Ref{Any}(nothing)
        note_ = Ref{Any}(nothing)
        state = Ref{Any}(nothing)
        @simulation begin
            d = doorman(out)
            @schedule at 0.0 d
            @schedule at 0.0 knocker(d, 2.0)
            @schedule at 1.0 snatch(d, note_)
            @schedule at 2.5 Event("look", () -> (state[] = (d.state, note_[].time)))
            @schedule at 3.0 Event("back", () -> EventLoom.resume(d, note_[]))
            start_simulation()
        end
        @test state[] == (:interrupted, 0.0)
        @test RUN == ["1.0: snatched", "3.0: let in", "3.0: knocked, got nothing"]
    end

    @testset "@send and @accept explain their errors" begin
        failure(body) = try
            @simulation body()
            nothing
        catch e
            e isa TaskFailedException ? e.task.exception : e
        end
        # To a process that has terminated
        pe = failure(() -> begin
            i = idle()
            @schedule at 0.0 i
            @schedule at 0.0 knocker(i, 1.0)
            start_simulation()
        end)
        @test pe isa EventLoom.ProcessError
        @test pe.exception isa ArgumentError
        @test occursin("has terminated, so it can't accept knock", pe.exception.msg)
        # To itself
        pe = failure(() -> begin
            @schedule at 0.0 selfish()
            start_simulation()
        end)
        @test occursin("can't send knock to itself", pe.exception.msg)
        # From an event
        e = failure(() -> begin
            d = doorman(Ref{Any}(nothing))
            @schedule at 0.0 d
            @schedule at 1.0 Event("send", () -> @send d knock())
            start_simulation()
        end)
        @test e == ErrorException("@send must be called within a process")
        # Bad signatures
        @test_throws ArgumentError @macroexpand @accept c notacall
        @test_throws ArgumentError @macroexpand @accept c knock(x)
        @test_throws ArgumentError @macroexpand @accept c notacall begin 1 end
        @test_throws ArgumentError @macroexpand @send p notacall
        @test_throws ArgumentError @macroexpand @send 3 knock()
    end

    @testset "a Variable used in several simulations gathers all their data" begin
        # One run after another: 0 for 2, 10 for 8, then 10 for 5, 30 for 5
        v = Variable(0.0; history = true)
        for (d, x, stop) in ((2.0, 10.0, 10.0), (5.0, 30.0, 10.0))
            @simulation begin
                @schedule at d Event("set", () -> (v.value = x))
                @schedule at stop ping(stop)
                start_simulation()
            end
        end
        @test v.stats.n == 20.0
        @test v.stats.mean ≈ (0 * 2 + 10 * 8 + 10 * 5 + 30 * 5) / 20
        @test sum(v.history.durations) == 20.0

        # A resource reused the same way: busy 2 of 10, then 8 of 10
        r = Resource(1)
        for d in (2.0, 8.0)
            @simulation begin
                @schedule at 0.0 shopper(r, "a", d)
                @schedule at 10.0 ping(d)
                start_simulation()
            end
        end
        @test (r.allocated.stats.n, r.allocated.stats.mean) == (20.0, 0.5)

        # In a nested simulation, the outer data carries on where it left off:
        # 1 for 5 outside, 1 for 3 inside, then 1 for 5 outside
        inner = Ref{Any}(nothing)
        w = @simulation begin
            w = Variable(1.0)
            @schedule at 5.0 Event("nest", () -> @simulation begin
                inner[] = Variable(2.0)
                @schedule at 3.0 Event("touch", () -> (w.value = 1.0))
                start_simulation()
            end)
            # Read outside, the inner variable has its 3 units, and no more
            @schedule at 5.0 Event("read", () -> (inner[] = inner[].stats.n))
            @schedule at 10.0 Event("touch", () -> (w.value = 1.0))
            start_simulation()
            w
        end
        @test inner[] == 3.0
        @test w.stats.n == 13.0
    end

    @testset "a waiting process can't be scheduled or resumed" begin
        attempt(f) = try f(); nothing catch e; e end
        # Waiting for a resource: b is still served once, when a is done
        empty!(RUN)
        r = Resource(1)
        errs = Any[]
        @simulation begin
            b = shopper(r, "b", 1.0)
            @schedule at 0.0 shopper(r, "a", 10.0)
            @schedule at 1.0 b
            @schedule at 2.0 Event("wake", () -> begin
                push!(errs, attempt(() -> @schedule now b))
                push!(errs, attempt(() -> @schedule immediate b))
                push!(errs, attempt(() -> @schedule at 3.0 b))
                push!(errs, attempt(() -> @schedule in 1.0 b))
                push!(errs, attempt(() -> EventLoom.resume(b, b.notice)))
            end)
            start_simulation()
        end
        @test length(errs) == 5
        @test all(e -> e isa ArgumentError &&
                       occursin("waiting for a resource", e.msg), errs)
        @test RUN == ["0.0: a starts", "10.0: a ends", "10.0: b starts",
                      "11.0: b ends"]
        @test (length(r.queue), r.available.value) == (0, 1)

        # Waiting for a reply, or for a message: the exchange still works
        empty!(RUN)
        empty!(errs)
        @simulation begin
            s = busyman()
            k = knocker(s, 1.0)
            d = doorman(Ref{Any}(nothing))
            foreach(p -> (@schedule at 0.0 p), (s, k, d))
            @schedule at 2.0 Event("wake", () -> begin
                push!(errs, attempt(() -> @schedule now k))
                push!(errs, attempt(() -> @schedule now d))
            end)
            start_simulation()
        end
        @test occursin("reply to a message", errs[1].msg)
        @test occursin("waiting for a message", errs[2].msg)
        @test RUN == ["10.0: busy done", "10.0: busy let in",
                      "10.0: knocked, got nothing"]
    end

    @testset "an interrupted process can't be scheduled, only resumed" begin
        for schedule_it in (p -> (@schedule now p), p -> (@schedule immediate p),
                            p -> (@schedule at 1.0 p), p -> (@schedule at 6.0 p),
                            p -> (@schedule in 2.0 p))
            empty!(RUN)
            @simulation begin
                p = longjob()
                @schedule at 0.0 p
                @schedule at 4.0 Event("try", () -> begin
                    notice = interrupt(p)
                    err = try schedule_it(p) catch e; e end
                    @test err isa ArgumentError && occursin("resume", err.msg)
                    @test notice.time == 6.0       # the time left is kept
                    @test p.state === :interrupted
                    resume(p, notice)
                end)
                start_simulation()
            end
            @test RUN == ["10.0: longjob wakes"]
        end
    end

    @testset "a resume that fails changes nothing" begin
        empty!(RUN)
        out = Ref{Any}(nothing)
        @simulation begin
            p = sleeper()                       # works until 5
            n = napper()                        # suspends itself
            @schedule at 0.0 p
            @schedule at 0.0 n
            @schedule at 1.0 Event("resume", () -> begin
                a = try EventLoom.resume(p, p.notice) catch e; e end
                bad = Notice(-1.0, n)
                b = try EventLoom.resume(n, bad) catch e; e end
                out[] = (a, p.state, b, n.state, bad.time)
            end)
            start_simulation()
        end
        a, pstate, b, nstate, badtime = out[]
        @test a isa ArgumentError && occursin("already scheduled", a.msg)
        @test b isa ArgumentError && occursin("0 or more", b.msg)
        @test (pstate, nstate, badtime) == (:working, :suspended, -1.0)
        @test RUN == ["5.0: sleeper wakes"]
    end

    @testset "suspend outside a process explains the error" begin
        err = @simulation begin
            try suspend() catch e; e end
        end
        @test err == ErrorException("suspend must be called within a process")
    end
end

# Plotting through the Plots extension. Plots is loaded here, after the tests
# above, and GR runs headless so no plot window opens.
ENV["GKSwstype"] = "100"
using Plots

@testset "plot_history with Plots" begin
    @test Base.get_extension(EventLoom, :EventLoomPlotsExt) !== nothing
    mktempdir() do dir
        acc = Variable(0.0; history = true)  # accumulated: a step plot
        @simulation begin
            @schedule at 0.0 stepper(acc)
            start_simulation()
        end
        file = joinpath(dir, "accumulated.png")
        @test plot_history(acc; file = SubString(file), title = SubString("Steps")) === nothing
        @test isfile(file)

        ints = Variable(1; data = :tally, history = true)  # bar per value
        foreach(x -> ints.value = x, (2, 2, 3))
        file = joinpath(dir, "tallied-ints.png")
        @test plot_history(ints; file = file) === nothing
        @test isfile(file)

        reals = Variable(0.5; data = :tally, history = true)  # histogram
        foreach(x -> reals.value = x, (1.5, 2.5, 2.5))
        file = joinpath(dir, "tallied-reals.png")
        @test plot_history(reals; file = file) === nothing
        @test isfile(file)

        # Integers far apart don't get a bar each, which would take too much
        # memory, and the range of small types doesn't overflow
        function tally(values)
            v = Variable{eltype(values)}(; data = :tally, history = true)
            foreach(x -> v[] = x, values)
            return v
        end
        for (i, values) in enumerate(([1, 50, 10^12], [typemin(Int), typemax(Int)],
                                      Int8[-100, 100], [true, false, true],
                                      [big(2)^70, big(2)^70 + 1]))
            file = joinpath(dir, "wide-$i.png")
            @test plot_history(tally(values); file = file) === nothing
            @test isfile(file)
        end
        wide = tally([1, 50, 1_000_000])
        @test (@allocated plot_history(wide)) < 100 * 2^20

        # Tallies with no values yet explain the problem
        for T in (Int, Float64)
            empty = Variable{T}(; data = :tally, history = true)
            err = try plot_history(empty) catch e; e end
            @test err isa ArgumentError
            @test occursin("no values to plot", err.msg)
        end
    end
end

include("continuous.jl")
include("monitors.jl")
