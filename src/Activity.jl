#  _____                 _   _                             _ _   |  Events and processes
# | ____|_   _____ _ __ | |_| |    ___   ___  _ __ ___    (_) |  |  woven together
# |  _| \ \ / / _ \ '_ \| __| |   / _ \ / _ \| '_ ` _ \   | | |  |
# | |___ \ V /  __/ | | | |_| |__| (_) | (_) | | | | | |_ | | |  |  M. Douglas Williams
# |_____| \_/ \___|_| |_|\__|_____\___/ \___/|_| |_| |_(_)/ |_|  |  and other contributors
#                                                       |__/     |
#
# A discrete-event simulation engine and language in Julia.
#
# Licensed under the MIT License. See LICENSE.md file in the project root for full license
# information.

# This is a placeholder for the future definition of an activity.

"""
    Activity

Represents an activity in a simulation.

# Fields
- `name::String`: the name of the activity (used in tracing)
- `enter::Union{Event, Nothing}`: the enter event for the activity
- `duration::Function`: the function to compute the activity duration
- `exit::Union{Event, Nothing}`: the exit event for the activity
"""
struct Activity <: ActiveElement
    name::String
    enter::Union{Event, Nothing}
    duration::Function
    exit::Union{Event, Nothing}
end

"Prints the activity name to the IO stream."
Base.show(io::IO, activity::Activity) =
    print(io, "Activity $(activity.name)")

"""
    @activity <sig> begin
        <body>
    end

Reserved for defining activities, which aren't supported yet. Using it throws an
`ArgumentError`.
"""
macro activity(args...)
    throw(ArgumentError("@activity isn't supported yet: use @event or " *
                        "@process instead"))
end
