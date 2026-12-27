-- Closing a pipe does not reap the child. Both request paths must collect it
-- even if the first termination attempt raced with setpgid().
return function(process, scheduler, pid, terminate)
    local function collect()
        if terminate then process.terminateSubProcess(pid) end
        if not process.isSubProcessDone(pid) then
            scheduler:scheduleIn(0.1, collect)
        end
    end
    collect()
end
