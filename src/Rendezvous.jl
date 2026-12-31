#  _____                 _   _                             _ _   |  Events and processes
# | ____|_   _____ _ __ | |_| |    ___   ___  _ __ ___    (_) |  |  woven together
# |  _| \ \ / / _ \ '_ \| __| |   / _ \ / _ \| '_ ` _ \   | | |  |
# | |___ \ V /  __/ | | | |_| |__| (_) | (_) | | | | | |_ | | |  |  M. Douglas Williams
# |_____| \_/ \___|_| |_|\__|_____\___/ \___/|_| |_| |_(_)/ |_|  |  and other contributors
#                                                       |__/     |
#
# A discrete-event and continuous simulation engine and language in Julia.
#
# Licensed under the MIT License. See LICENSE.md file in the project root for full license
# information.

"""
    Message <: AbstractMessage

Represents a message being sent to a process.

# Fields
- `time::Float64` - the time the message was sent
- `caller::Process` - the process sending the message
- `name::Symbol` - the type of message being sent
- `args::Array{Any, 1}` - the arguments for the message
"""
struct Message <: AbstractMessage
    time::Float64
    caller::Process
    name::Symbol
    args::Array{Any, 1}
end

"Return whether `acceptor` takes `message`: its name, and its arguments."
_takes(acceptor::Acceptor, message::Message) =
    acceptor.name === message.name && _applicable(acceptor.proc, message.args)

# applicable(proc, args...), which is several times faster without the splat for
# the sender and up to two arguments, as most messages have
function _applicable(proc::Function, args::Vector{Any})
    n = length(args)
    n == 1 && return applicable(proc, args[1])
    n == 2 && return applicable(proc, args[1], args[2])
    n == 3 && return applicable(proc, args[1], args[2], args[3])
    return applicable(proc, args...)
end

"""
    _find_message!(process::Process, acceptors, open)

Find the message that was sent first, of those in the queue of `process` that
one of the `acceptors` takes whose value in `open` is true. Return the message
and the number of the first such acceptor, or `nothing` if there is none.

A message found on the way that has the name of an open acceptor, but arguments
that none of the `acceptors` take, can't be right. It fails (see [`@send`](@ref))
and is taken out of the queue.
"""
function _find_message!(process::Process, acceptors::Vector{Acceptor}, open)
    found = nothing
    wrong = nothing                 # or a vector of messages, which is rare
    for message::Message in process.queue
        ndx, named = 0, false
        for i in eachindex(acceptors)
            open[i] && acceptors[i].name === message.name || continue
            named = true
            _takes(acceptors[i], message) && (ndx = i; break)
        end
        if ndx > 0
            found = (message, ndx)
            break
        end
        if named && !any(acceptor -> _takes(acceptor, message), acceptors)
            isnothing(wrong) && (wrong = Message[])
            push!(wrong, message)
        end
    end
    isnothing(wrong) || _refuse_wrong!(process, acceptors, wrong)
    return found
end

"Fail the messages in `wrong`, whose arguments none of the `acceptors` take."
function _refuse_wrong!(process::Process, acceptors::Vector{Acceptor},
                        wrong::Vector{Message})
    filter!(message -> !any(==(message), wrong), process.queue)
    # _reply! puts each sender first, so start with the last
    for message in reverse(wrong)
        _reply!(message,
                FailedMessage(_wrong_arguments(process, message, acceptors)))
    end
    return nothing
end

function _wrong_arguments(process::Process, message::Message, acceptors)
    accepted = [acceptor.signature for acceptor in acceptors
                if acceptor.name === message.name]
    # The first argument is the sender
    sent = _call_name(string(message.name), Tuple(message.args[2:end]), ())
    return ArgumentError("$(process.name) accepts $(join(accepted, " or ")), " *
                         "not $sent")
end

"""
    _accepts(process::Process, name::Symbol)

Return `true` if `process` is waiting in [`@accept`](@ref) for a message called
`name`, and isn't already scheduled to take one.
"""
_accepts(process::Process, name::Symbol) =
    process.state === :accepting && isnothing(process.scheduled_in) &&
    any(acceptor -> acceptor.name === name, process.acceptors)

"""
    _await_rendezvous(process::Process)

Wait in `process`, in the `:accepting` state, until a message one of its
acceptors takes is in its queue, and return that message and acceptor. A
message already queued is taken at once, without waiting.
"""
function _await_rendezvous(process::Process)
    acceptors = process.acceptors
    open = (true,)                  # @accept has only one acceptor
    while true
        found = _find_message!(process, acceptors, open)
        if !isnothing(found)
            message, ndx = found
            deleteat!(process.queue, findfirst(==(message), process.queue))
            return (message, acceptors[ndx])
        end
        process_state!(process, :accepting)
        _pause!(process)
    end
end

"""
Send `response` to the sender of `message` and let it continue now, unless it
was cancelled while it waited.
"""
function _reply!(message::Message, response)
    caller = message.caller
    sending = caller.sending
    !isnothing(sending) && sending[2] === message || return nothing
    caller.sending = nothing
    caller.response = response
    schedule_immediate(caller.notice)
    return nothing
end

"""
    FailedMessage(exception)

The response to a message that won't be answered. [`@send`](@ref) throws
`exception` in the sender.
"""
struct FailedMessage
    exception::Any
end

"""
Fail the messages in the queue of `process`, which has ended. Their senders
continue now, in the order they sent them.
"""
function _refuse_queued!(process::Process)
    queue = getfield(process, :queue)
    (isnothing(queue) || isempty(queue)) && return nothing
    # _reply! puts each sender first, so start with the last
    for message in reverse(queue)
        _reply!(message, FailedMessage(_not_accepted(process, message.name)))
    end
    empty!(queue)
    return nothing
end

_not_accepted(process::Process, name::Symbol) =
    ArgumentError("$process has terminated, so it can't accept $name")

"""
    _answer!(process::Process, message::Message, acceptor::Acceptor)

Run the body of an [`@accept`](@ref) in `process`, and send its value to the
sender of `message`. Return the value. If the body throws, the message fails.
"""
function _answer!(process::Process, message::Message, acceptor::Acceptor)
    response = try
        acceptor.proc(message.args...)
    catch
        _reply!(message, FailedMessage(ArgumentError(
            "$(process.name) didn't finish answering $(message.name)")))
        rethrow()
    end
    _reply!(message, response)
    return response
end

"""
    _accept(process::Process, name::Symbol)

Wait until `process` receives the message `name()`, then reschedule its
sender with a `nothing` response and return the sender. Used by the
[`@accept`](@ref) form without a body.
"""
function _accept(process::Process, name::Symbol)
    # A new array each time, so processes never share their acceptors
    process.acceptors = [Acceptor(name, caller -> nothing, "$name()")]
    message, _ = _await_rendezvous(process)
    _reply!(message, nothing)
    return message.caller
end

"""
    @accept <caller> <signature>

Accept a message from `caller` with the given `signature`, which has no
arguments, e.g. `@accept caller ping()`. The sender receives `nothing` as its
response.

`caller` is set, in the enclosing scope, to the process instance that sent the
message, and is also the value of the `@accept` expression.

If no such message is waiting, the process waits for one in the `:accepting`
state. Messages with other names stay queued for a later `@accept`. A waiting
process can be taken out of the wait with [`interrupt`](@ref); when it is
resumed, it waits again.
"""
macro accept(caller::Symbol, sig)
    @capture(sig, f_Symbol()) ||
        throw(ArgumentError("@accept: the second argument must be a " *
                            "signature with no arguments, such as ping(), " *
                            "given $sig"))
    return :($(esc(caller)) = _accept(_own_process("@accept"), $(QuoteNode(f))))
end

"""
    @accept <caller> <signature> begin
        <body>
    end

Accept a message from `caller` with the given `signature`, run the body, and
send its value to the sender as the response. The sender waits until the body
has finished, so the body can take simulated time, for example with
[`work`](@ref). The value of the `@accept` expression is the response. A
`return` in the body ends only the body, not the process, and gives the
response. If an error, or [`cancel`](@ref), ends the body, `@send` throws an
`ArgumentError` in the sender.

The `signature` is <name>(<arg>...) where `name` is the name associated with
the message and the `arg`s are bound to the corresponding values in the
message. `caller` is bound, in the body, to the process that sent it.

The process waits for the message as with `@accept` without a body.
"""
macro accept(caller::Symbol, sig, body)
    @capture(sig, f_Symbol(xs__)) ||
        throw(ArgumentError("@accept: the second argument must be a " *
                            "signature such as add(x, y), given $sig"))
    name = QuoteNode(f)
    args = Expr(:tuple, caller, xs...)
    proc = Expr(:->, args, body)
    quote
        let process = _own_process("@accept")
            # A new array each time, so processes never share their acceptors
            process.acceptors = [Acceptor($name, $(esc(proc)), $(string(sig)))]
            message, acceptor = _await_rendezvous(process)
            _answer!(process, message, acceptor)
        end
    end
end

"""
    SelectTimer(process)

An element on the future event list at the deadline of the `@else` branch of an
[`@select`](@ref) that `process` is waiting in. It is live until that `@select`
ends, however it ends, and then stale and skipped, so it doesn't keep a run
going.
"""
mutable struct SelectTimer <: ActiveElement
    const process::Process
    live::Bool
end

_is_live(timer::SelectTimer) = timer.live

"""
    _expire!(sim::Simulation, timer::SelectTimer)

Let the process of `timer`, whose `@else` deadline has come, continue now, if
it is still waiting. Return whether it was. An interrupted process gives up when
it is resumed instead.
"""
function _expire!(sim::Simulation, timer::SelectTimer)
    timer.live = false
    process = timer.process
    (process.state === :accepting && isnothing(process.scheduled_in)) ||
        return false
    schedule_now(sim, process.notice)
    return true
end

"The deadline of `@else in delta`: `delta` from now."
function _else_in(delta)
    delta isa Real && !isnan(delta) && delta >= 0 ||
        throw(ArgumentError("@else in needs a delay of 0 or more, got $delta"))
    return current_time() + Float64(delta)
end

"The deadline of `@else at time`, which can't be earlier than now."
function _else_at(time)
    time isa Real && !isnan(time) && time >= current_time() ||
        throw(ArgumentError("@else at needs a time no earlier than the current " *
                            "time, $(current_time()), got $time"))
    return Float64(time)
end

"""
    _select(process::Process, acceptors::Vector{Acceptor}, open::Tuple,
            deadline = nothing)

Wait until a message that an open branch of [`@select`](@ref) accepts is in the
queue of `process`, and return the number of that branch. `acceptors` has what
each branch accepts, and `open` the values of the conditions.
The message goes to the front of the queue, for the `@accept` in the branch to
take.

With a `deadline`, the time of an `@else` branch, return 0 instead if no such
message is there by then. A message sent at the deadline is still taken.
"""
function _select(process::Process, acceptors::Vector{Acceptor}, open::Tuple,
                 deadline::Union{Nothing, Float64} = nothing)
    for value in open
        value isa Bool ||
            throw(ArgumentError("@select: a @when condition must be true or " *
                                "false, got $value"))
    end
    any(open) || (!isnothing(deadline) && deadline < Inf) ||
        error("@select: no @when condition is true, so $(process.name) would " *
              "wait forever")
    process.acceptors = acceptors[collect(open)]
    timer = nothing
    try
        while true
            found = _find_message!(process, acceptors, open)
            if !isnothing(found)
                message, ndx = found
                # To the front, so the branch's @accept takes it without looking
                # at the others, which other branches may accept
                queue = process.queue
                if first(queue) !== message
                    deleteat!(queue, findfirst(==(message), queue))
                    pushfirst!(queue, message)
                end
                return ndx
            end
            if !isnothing(deadline)
                if current_time() >= deadline
                    process.acceptors = Acceptor[]      # it no longer waits
                    return 0
                end
                if isnothing(timer) && deadline < Inf
                    timer = SelectTimer(process, true)
                    schedule(_sim(), Notice(deadline, timer))
                end
            end
            process_state!(process, :accepting)
            _pause!(process)
        end
    finally
        # However it ends, its deadline no longer matters
        isnothing(timer) || (timer.live = false)
    end
end

"Return whether `ex` calls the macro `name`, also as `EventLoom.name`."
_is_macro(ex, name::Symbol) =
    Meta.isexpr(ex, :macrocall) &&
    (ex.args[1] === name || (Meta.isexpr(ex.args[1], :.) &&
                             ex.args[1].args[end] == QuoteNode(name)))

"""
    _else_branch(ex)

Return the deadline expression and the body of the `@else` branch `ex` of an
[`@select`](@ref). Throw an `ArgumentError` if it isn't `@else now`, `@else in
delta` or `@else at time`, followed by a `begin ... end` block.
"""
function _else_branch(ex)
    # The arguments are the macro's name, a line number, and the rest
    args = ex.args[3:end]
    usage = "@select: @else takes now, in <delay> or at <time>, then a " *
            "begin ... end block, given $ex"
    if length(args) == 2 && args[1] === :now
        deadline, body = :(current_time()), args[2]
    elseif length(args) == 3 && args[1] === :in
        deadline, body = :(_else_in($(esc(args[2])))), args[3]
    elseif length(args) == 3 && args[1] === :at
        deadline, body = :(_else_at($(esc(args[2])))), args[3]
    else
        throw(ArgumentError(usage))
    end
    Meta.isexpr(body, :block) || throw(ArgumentError(usage))
    return deadline, body
end

"""
    _select_branches(body)

Split the body of [`@select`](@ref) into its branches, each a tuple of the
condition, an expression for its [`Acceptor`](@ref), and the expression to run,
and its `@else` branch, a tuple of the deadline expression and the expression to
run, or `nothing`. Throw an `ArgumentError` for anything else in the body.
"""
function _select_branches(body)
    branches = Tuple{Any, Expr, Any}[]
    sends = []
    otherwise = nothing
    for ex in _lines(body)
        isnothing(otherwise) ||
            throw(ArgumentError("@select: @else must be the last branch, and " *
                                "there can be only one"))
        if _is_macro(ex, Symbol("@else"))
            otherwise = _else_branch(ex)
            continue
        end
        condition, branch = true, ex
        if _is_macro(ex, Symbol("@when"))
            # The arguments are the macro's name, a line number, and the rest
            length(ex.args) == 4 ||
                throw(ArgumentError("@select: @when takes a condition and a " *
                                    "begin ... end block"))
            condition, branch = ex.args[3:4]
        end
        lines = _lines(branch)
        if !isempty(lines) && !isnothing(_send_call(lines[1]))
            branch === ex ||
                throw(ArgumentError("@select: a branch that starts with @send " *
                                    "can't have @when, given $ex"))
            push!(sends, branch)
            continue
        end
        !isempty(lines) && _is_macro(lines[1], Symbol("@accept")) ||
            throw(ArgumentError("@select: each branch must start with " *
                                "@accept or @send, given $ex. A branch of " *
                                "several lines needs a begin ... end block " *
                                "around it"))
        sig = length(lines[1].args) >= 4 ? lines[1].args[4] : nothing
        Meta.isexpr(sig, :call) && sig.args[1] isa Symbol ||
            throw(ArgumentError("@select: @accept needs a caller and a " *
                                "signature such as add(x, y), given " *
                                "$(lines[1])"))
        # A function that does nothing shows which arguments the branch takes
        proc = Expr(:->, Expr(:tuple, lines[1].args[3], sig.args[2:end]...), nothing)
        acceptor = :(Acceptor($(QuoteNode(sig.args[1])), $(esc(proc)),
                              $(string(sig))))
        push!(branches, (condition, acceptor, branch))
    end
    if !isempty(sends)
        length(sends) == 1 && isempty(branches) ||
            throw(ArgumentError("@select: a branch that starts with @send " *
                                "must be the only one, apart from @else"))
        return sends[1], otherwise
    end
    isempty(branches) &&
        throw(ArgumentError("@select: the body needs at least one @accept " *
                            "or @send"))
    return branches, otherwise
end

"The expressions of `ex`, without line numbers, if it is a block, or else `ex`."
_lines(ex) = Meta.isexpr(ex, :block) ?
    filter(arg -> !(arg isa LineNumberNode), ex.args) : Any[ex]

"""
    _send_call(line)

Return the `@send` call that `line`, the first line of a branch of
[`@select`](@ref), is, as `@send callee message(...)` or `x = @send ...`, or
`nothing` if it is neither.
"""
function _send_call(line)
    _is_macro(line, Symbol("@send")) && return line
    Meta.isexpr(line, :(=)) && _is_macro(line.args[2], Symbol("@send")) &&
        return line.args[2]
    return nothing
end

"""
    _select_send(branch, otherwise)

The code of an [`@select`](@ref) whose only branch, `branch`, starts with
`@send`, with `otherwise`, the deadline and body of its `@else` branch, or
`nothing`.
"""
function _select_send(branch, otherwise)
    lines = _lines(branch)
    call = _send_call(lines[1])
    # The arguments are the macro's name, a line number, the callee and message
    length(call.args) == 4 && Meta.isexpr(call.args[4], :call) &&
        call.args[4].args[1] isa Symbol ||
        throw(ArgumentError("@select: @send needs a process and a message " *
                            "such as add(2, 3), given $call"))
    callee, sig = call.args[3], call.args[4]
    # The branch, with the response in place of the @send
    response = gensym("response")
    first = lines[1] === call ? response : Expr(:(=), lines[1].args[1], response)
    body = Expr(:block, first, lines[2:end]...)
    deadline = isnothing(otherwise) ? :nothing : otherwise[1]
    else_body = isnothing(otherwise) ? nothing : otherwise[2]
    quote
        sent, $(esc(response)) = let sender = _own_process("@select")
            _send_or_else(sender, $(esc(callee)), $(QuoteNode(sig.args[1])),
                          Any[sender, $(esc.(sig.args[2:end])...)], $deadline)
        end
        if sent
            $(esc(body))
        else
            $(esc(else_body))
        end
    end
end

"""
    @select begin
        @when <condition> begin
            @accept <caller> <signature> ...
            <body>
        end
        ...
        @else in <delay> begin        # optional; or @else now, or @else at <time>
            <body>
        end
    end

Accept one message, of any of several kinds, and run the branch that accepts
it. Each branch starts with an [`@accept`](@ref), with or without a body, and
the rest of the branch runs after the message has been accepted. The value of
`@select` is the value of the branch.

A branch is open if its `condition` is true. A branch without `@when`, either
an `@accept` by itself or a `begin ... end` block that starts with one, is
always open. The process takes the message that was sent first of those an open
branch accepts, or waits for one, as with `@accept`. Messages that no open
branch accepts stay queued. Branches can accept the same name with different
arguments. If several open branches accept a message, the first one listed takes
it.

The conditions are checked once, when the process reaches `@select`, and not
again while it waits, unlike the `@when` of an [`@activity`](@ref). They must
be `true` or `false`, and normally depend on the process's own variables. It is
an error if no branch is open, as the process would wait forever, unless there
is an `@else` branch.

An `@else` branch, which must be the last, limits the wait. If no open branch
has a message by its time, the `@else` body runs instead, and gives the value of
`@select`. `@else now` doesn't wait at all, but takes a message that is already
waiting. So does a delay of 0: a message sent later at the same time is too
late. `@else in delay` waits for `delay` from when the process reaches
`@select`, and `@else at time` until `time`, which can't be earlier than the
current time. If the process waits, a message sent at the deadline itself is
still accepted. The deadline is fixed: a process taken out of the wait with [`interrupt`](@ref)
and resumed after it runs `@else` at once, unless a message has come meanwhile.

The branches are part of the process, like those of an `if`, so they can change
its variables, and leave a loop around `@select` with `break`.

## Sending with a deadline

    @select begin
        begin
            <response> = @send <callee> <name>(<arg>...)
            <body>
        end
        @else in <delay> begin        # or @else now, or @else at <time>
            <body>
        end
    end

With a branch that starts with [`@send`](@ref) instead, by itself or as
`x = @send ...`, the process sends the message and waits, as `@send` does,
for `callee` to accept it until the deadline of the `@else` branch. If `callee`
accepts it by then, at the deadline itself too, the rest of the branch runs
with the response, and the value of `@select` is the branch's, or the response
for a `@send` by itself. If not, the message is taken back out of `callee`'s
queue, and the `@else` body runs instead. With `@else now`, `callee` must accept
it at the current time: it is waiting in an `@accept` for the message, or
reaches one before the clock moves. Once the message is accepted, the
sender waits for the response, however long the `@accept` body takes. As with
`@send`, it is an error if `callee` ends before it accepts the message.

A `@send` branch must be the only branch apart from `@else`, without `@when`.

# Example
```julia
@process buffer(capacity) begin
    items = []
    while true
        @select begin
            @when length(items) < capacity begin
                @accept caller put(item) begin
                    push!(items, item)
                end
            end
            @when !isempty(items) begin
                @accept caller take() begin
                    popfirst!(items)
                end
            end
            @else in 60.0 begin
                break                   # idle for an hour: close
            end
        end
    end
end
```
"""
macro select(body)
    branches, otherwise = _select_branches(body)
    branches isa Vector || return _select_send(branches, otherwise)
    conditions = [esc(condition) for (condition, _, _) in branches]
    acceptors = [acceptor for (_, acceptor, _) in branches]
    # if ndx == 1 ... elseif ndx == 2 ... else the last one, which is the @else
    # branch, number 0, if there is one
    last = isnothing(otherwise) ? length(branches) : length(branches) + 1
    chain = isnothing(otherwise) ? esc(branches[end][3]) : esc(otherwise[2])
    for i in last-1:-1:1
        chain = Expr(:if, :(ndx == $i), esc(branches[i][3]), chain)
    end
    deadline = isnothing(otherwise) ? :nothing : otherwise[1]
    quote
        ndx = let process = _own_process("@select")
            _select(process, Acceptor[$(acceptors...)], ($(conditions...),),
                    $deadline)
        end
        $chain
    end
end

"""
    _send(sender::Process, callee::Process, name::Symbol, args::Vector{Any})

Put the message `name(args...)` in the queue of `callee`, wake `callee` if it
is waiting in [`@accept`](@ref) for it, and wait in `sender`, in the
`:delayed` state, until it is accepted. Return the response.
"""
function _send(sender::Process, callee::Process, name::Symbol, args::Vector{Any},
               deadline::Union{Nothing, Float64} = nothing)
    callee === sender &&
        throw(ArgumentError("$sender can't send $name to itself"))
    callee.state === :terminated &&
        throw(_not_accepted(callee, name))
    message = Message(current_time(), sender, name, args)
    push!(callee.queue, message)
    sender.sending = (callee, message)
    _accepts(callee, name) && schedule_immediate(callee.notice)
    timer = nothing
    if !isnothing(deadline) && deadline < Inf
        timer = SendTimer(sender, message, true)
        schedule(_sim(), Notice(deadline, timer))
    end
    try
        process_state!(sender, :delayed)
        _pause!(sender)
    finally
        # However the wait ends, its deadline no longer matters
        isnothing(timer) || (timer.live = false)
    end
    response = sender.response
    response isa FailedMessage && throw(response.exception)
    return response
end

"""
    NotAccepted()

The response to a message that [`SendTimer`](@ref) took back because it wasn't
accepted by the deadline of an `@else` branch.
"""
struct NotAccepted end

"""
    SendTimer(process, message)

An element on the future event list at the deadline of the `@else` branch of an
[`@select`](@ref) with a `@send` branch. It is live until `process` gets the
response to `message`, or gives up, and then stale and skipped, so it doesn't
keep a run going.
"""
mutable struct SendTimer <: ActiveElement
    const process::Process
    const message::Message
    live::Bool
end

_is_live(timer::SendTimer) = timer.live

"""
    _expire!(sim::Simulation, timer::SendTimer)

Take back the message of `timer`, whose `@else` deadline has come, and let its
sender continue now, if the message is still waiting in the callee's queue.
Return whether it was. Once accepted, the message is answered, however long that
takes.
"""
function _expire!(sim::Simulation, timer::SendTimer)
    timer.live = false
    sender, message = timer.process, timer.message
    sending = sender.sending
    !isnothing(sending) && sending[2] === message || return false
    queue = sending[1].queue
    ndx = findfirst(queued -> queued === message, queue)
    isnothing(ndx) && return false
    deleteat!(queue, ndx)
    sender.sending = nothing
    sender.response = NotAccepted()
    schedule_now(sim, sender.notice)
    return true
end

"""
    _send_or_else(sender::Process, callee::Process, name::Symbol,
                  args::Vector{Any}, deadline)

Send as [`@send`](@ref) does, but take the message back if `callee` hasn't
accepted it by `deadline`, if that isn't `nothing`. Return `(true, response)`,
or `(false, nothing)` if it was taken back.
"""
function _send_or_else(sender::Process, callee::Process, name::Symbol,
                       args::Vector{Any}, deadline::Union{Nothing, Float64})
    response = _send(sender, callee, name, args, deadline)
    response isa NotAccepted && return (false, nothing)
    return (true, response)
end

"""
    @send <callee> <name>(<arg>...)

Send the message `name(args...)` from the current process to the process
`callee`, and wait until `callee` accepts it with [`@accept`](@ref). Returns
the response: the value of the `@accept` body, or `nothing` for an `@accept`
without a body. Must be called within a process.

The message waits in `callee`'s queue until `callee` reaches an `@accept` for
it, so sending doesn't disturb a process that is working, holding or
suspended. Sending to a process that has terminated, or to the sending process
itself, throws an `ArgumentError`. So does a message that isn't answered
because `callee` ends first, for any reason, or because an error ends the body of
its `@accept`. The sender can catch it and carry on. To give up if `callee`
hasn't accepted the message by a deadline, send it in an [`@select`](@ref) with
an `@else` branch.

The arguments must match the signature in the `@accept`, or in one of the branches
of an [`@select`](@ref). If they don't, `@send` throws an `ArgumentError`, and
`callee` goes on waiting.

Two processes that send to each other both wait for ever, and so does one that
sends to `caller` in the body of the `@accept` that is answering it.
"""
macro send(callee, sig)
    if !(isa(callee, Symbol) ||
         isa(callee, Expr))
        throw(ArgumentError("@send: the first argument must be a symbol or " *
                            "expression, given $callee"))
    end
    if !(isa(sig, Expr) &&
             sig.head === :call &&
             length(sig.args) > 0 &&
             isa(sig.args[1], Symbol))
        throw(ArgumentError("@send: the second argument must be a signature " *
                            "such as add(2, 3), given $sig"))
    end
    name = QuoteNode(sig.args[1])
    quote
        let sender = _own_process("@send")
            _send(sender, $(esc(callee)), $name,
                  Any[sender, $(esc.(sig.args[2:end])...)])
        end
    end
end
