--! strict
local scheduler:Scheduler = {}

-- Custom Queue with O(1) dequeue performance using head/tail pointers.
-- Standard table.remove(t, 1) is O(n), which is unacceptable for high-load systems.
local Queue = {}
Queue.__index = Queue

-- Frame budget in seconds (0.002s = 2ms). 
-- Tasks in priorities > 1 will be deferred if the budget is exceeded.
local budget : number = 0.002

export type Queue<T> = typeof(setmetatable(
    {} :: {
        _first : number,
        _last : number,
        _queue : { T },
    },
    Queue
))

type TaskMetrics = {
    totalProcessed : number,
    lastFrameProcessed : number,
    activeBacklog : number,
    budgetUtilization : number,
    errorCount : number,
    averageTaskTime : number,
    maxWaitTime : number,
    budgetOverrunCount : number,
    priorityDistribution : {[number] : number},
    peakUtilization : number,
}

type Scheduler = {
    addTask: (task : () -> (), priority : number?) -> (),
    Update: () -> ()
}

--- Creates a new Queue instance.
function Queue.new<T>() : Queue<T>
    local self = setmetatable({
        _first = 0,
        _last = -1,
        _queue = {},
    }, Queue)

    return self
end

--- Checks if the queue is empty.
function Queue.isEmpty<T>(self : Queue<T>)
    return self._first > self._last
end

--- Adds an item to the end of the queue.
function Queue.enqueue<T>(self : Queue<T>, value : T)
    local last = self._last + 1
    self._last = last
    self._queue[last] = value
end


--- Removes and returns the first item in the queue.
-- @throws Error if the queue is empty.
function Queue.dequeue<T>(self : Queue<T>) : T
    if self:isEmpty() then
        error("Cannot dequeue: the queue is empty.")
    end   

    local first = self._first
    local value = self._queue[first]
    self._queue[first] = nil
    self._first = first + 1

    return value
end


-- [1] critical: Executed instantly (no budget limit).
-- [2] high: Limited by frame budget.
-- [3] background: Limited by frame budget, executed after higher priorities.
local schedulerQueue = {[1] = Queue.new(), [2] = Queue.new(), [3] = Queue.new()}

--- Adds a task to the scheduler.
-- @param task The function to be executed.
-- @param priority Optional priority (1-3). Defaults to 3 (Background).
function scheduler.addTask(task : () -> (), priority : number?) 
    schedulerQueue[priority or 3]:enqueue(task)
end

--- Main update loop. Processes tasks based on priority and frame budget.
function scheduler.Update()
    local start = os.clock()

    for priority = 1, 3 do
        while not schedulerQueue[priority]:isEmpty() do
            if priority > 1 and (os.clock() - start) > budget then return end

            local scheduledTask = schedulerQueue[priority]:dequeue()

            -- Error handling should be considered here for production environments.
            -- Using direct call for maximum performance in R&D stages.
            --task.spawn(scheduledTask) alternatively a pcall which chould be faster but kind of clunky.
            scheduledTask()

        end
    end
end

local RunService = game:GetService("RunService")

-- Bind the scheduler to the Heartbeat signal (post-physics frame step).
RunService.Heartbeat:Connect(function()
     -- feel free to remove the debug.profilebegin() and debug.profileend() if you are not going to use it.
     -- or just leave it, it shouldn't produce any noticeable or meaningful slow down of this scheduler.
    debug.profilebegin("TaskScheduler_Update")
    scheduler.Update()
    debug.profileend()
end)

return scheduler