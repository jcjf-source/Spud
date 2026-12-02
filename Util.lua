-- Spud shared helpers.

local ADDON, ns = ...

----------------------------------------------------------------------
-- Coalesce: run a function at most once per frame, however many events
-- ask for it. Several events often fire together (UNIT_POWER_UPDATE with
-- UNIT_POWER_FREQUENT, SPELL_UPDATE_USABLE with ACTIONBAR_UPDATE_USABLE...);
-- each used to trigger a full redraw. Now they mark the work pending and it
-- runs once on the next frame. The runner frame only ticks while work is
-- pending, and the two lists are swapped rather than reallocated.
----------------------------------------------------------------------
local pending, running = {}, {}
local runner = CreateFrame("Frame")
runner:Hide()
runner:SetScript("OnUpdate", function(self)
    self:Hide()
    pending, running = running, pending
    for fn in pairs(running) do
        running[fn] = nil
        fn()
    end
end)

function ns.Coalesce(fn)
    if not pending[fn] then
        pending[fn] = true
        runner:Show()
    end
end

----------------------------------------------------------------------
-- Measure: time Spud's heavy one-off operations (building the options,
-- restyling, creating bars / aura containers, spellbook scans) and keep each
-- one's worst time, so /spud perf can say what a spike actually was.
-- debugprofilestop() is a cheap millisecond clock; ordinary per-event work
-- isn't wrapped, only the big operations.
----------------------------------------------------------------------
local clock = debugprofilestop
local timings = {} -- name -> { worst = ms, count = n, total = ms }

function ns.Measure(name, fn, ...)
    if not clock then return fn(...) end
    local t0 = clock()
    local a, b, c = fn(...)
    local dt = clock() - t0
    local rec = timings[name]
    if not rec then
        rec = { worst = 0, count = 0, total = 0 }
        timings[name] = rec
    end
    rec.count, rec.total = rec.count + 1, rec.total + dt
    if dt > rec.worst then rec.worst = dt end
    return a, b, c
end

local function PrintTimings()
    local list = {}
    for name, rec in pairs(timings) do list[#list + 1] = { name = name, rec = rec } end
    if #list == 0 then return end
    table.sort(list, function(x, y) return x.rec.worst > y.rec.worst end)
    print("  slowest Spud operations this session (worst single run):")
    for i = 1, math.min(8, #list) do
        local r = list[i].rec
        print(("    %7.1f ms  %s  (%dx, avg %.1f ms)"):format(r.worst, list[i].name, r.count, r.total / r.count))
    end
end

----------------------------------------------------------------------
-- /spud perf: the client's own per-addon CPU numbers, where it has them.
----------------------------------------------------------------------
local P, M = C_AddOnProfiler, Enum and Enum.AddOnProfilerMetric
local hasProfiler = P and P.GetAddOnMetric and M and true or false

local function Metric(metric)
    if not (hasProfiler and metric) then return nil end
    local ok, v = pcall(P.GetAddOnMetric, ADDON, metric)
    if ok and type(v) == "number" then return v end
end

local function ms(v) return v and ("%.3f ms"):format(v) or "n/a" end

-- Our own combat window. The client's encounter metric only counts official
-- boss encounters (ENCOUNTER_START..END), which many fights never fire, so
-- while in combat we sample the recent average once a second and keep the
-- mean and worst sample of the last fight. One ticker, combat only.
local fight = { sum = 0, n = 0, peak = 0, start = 0 }
local lastFight -- { avg, peak, secs }
local sampler

local function Sample()
    local v = Metric(M and M.RecentAverageTime)
    if not v then return end
    fight.sum, fight.n = fight.sum + v, fight.n + 1
    if v > fight.peak then fight.peak = v end
end

local combatWatch = CreateFrame("Frame")
combatWatch:RegisterEvent("PLAYER_REGEN_DISABLED")
combatWatch:RegisterEvent("PLAYER_REGEN_ENABLED")
combatWatch:SetScript("OnEvent", function(_, event)
    if not hasProfiler then return end
    if event == "PLAYER_REGEN_DISABLED" then
        fight.sum, fight.n, fight.peak, fight.start = 0, 0, 0, GetTime()
        if not sampler then sampler = C_Timer.NewTicker(1, Sample) end
    else
        if sampler then sampler:Cancel(); sampler = nil end
        Sample()
        if fight.n > 0 then
            lastFight = { avg = fight.sum / fight.n, peak = fight.peak, secs = GetTime() - fight.start }
        end
    end
end)

function ns.PrintPerf()
    if not hasProfiler then
        ns.Print("this client has no addon profiler (C_AddOnProfiler).")
        return PrintTimings()
    end
    ns.Print("CPU time per frame (lower is better; 0.1 ms is ~0.6% of a 60 fps frame):")
    print("  recent average:  " .. ms(Metric(M.RecentAverageTime)))
    print("  session average: " .. ms(Metric(M.SessionAverageTime)))
    print("  peak:            " .. ms(Metric(M.PeakTime)))
    print("  last frame:      " .. ms(Metric(M.LastTime)))
    if lastFight then
        print(("  last combat:     %s average, %s worst second (%d s fight)"):format(
            ms(lastFight.avg), ms(lastFight.peak), lastFight.secs))
    else
        print("  last combat:     none yet this session")
    end
    local enc = Metric(M.EncounterAverageTime)
    if enc and enc > 0 then
        print("  last boss encounter: " .. ms(enc))
    end
    PrintTimings()
end
