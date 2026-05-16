--! strict
local scheduler = {}
local RunService: RunService = game:GetService("RunService")

local Queue = {}
Queue.__index = Queue

export type Queue<T> = typeof(setmetatable(
	{} :: {
		_first: number,
		_last: number,
		_queue: { T },
	},
	Queue
))

-- Frame budget in seconds (0.002s = 2ms).
-- Tasks in priorities > 1 will be deferred if the budget is exceeded.
local budget: number = 0.002
local smoothingFactor: number = 0.1
local profilingFramesLeft: number= 0
local currentSessionMetrics: TaskMetrics = nil
scheduler.LastReport = nil :: TaskMetrics?
local isProfiling: boolean = false

export type TaskMetrics = {
	totalProcessed: number,
	lastFrameProcessed: number,
	activeBacklog: number,
	budgetUtilization: number,
	errorCount: number,
	averageTaskTime: number,
	maxWaitTime: number,
	budgetOverrunCount: number,
	priorityDistribution: { [number]: number },
	peakUtilization: number,
	variance: number,
	m2: number,
	memoryUsageKB: number,
	sessionStartTime: number,
}

--- Creates a new Queue instance.
function Queue.new<T>(): Queue<T>
	local self = setmetatable({
		_first = 0,
		_last = -1,
		_queue = {},
	}, Queue)

	return self
end

--- Checks if the queue is empty.
function Queue.isEmpty<T>(self: Queue<T>)
	return self._first > self._last
end

--- Adds an item to the end of the queue.
function Queue.enqueue<T>(self: Queue<T>, value: T)
	local last = self._last + 1
	self._last = last
	self._queue[last] = value
end

--- Removes and returns the first item in the queue.
function Queue.dequeue<T>(self: Queue<T>): T
	if self:isEmpty() then
		error("Cannot dequeue: the queue is empty.")
	end

	local first = self._first
	local value = self._queue[first]
	self._queue[first] = nil
	self._first = first + 1

	return value
end

-- Gets the size of the queue based on simple math.
function Queue.size<T>(self: Queue<T>): number
	return self._last - self._first + 1
end

-- [1] critical: Executed instantly (no budget limit).
-- [2] high: Limited by frame budget.
-- [3] background: Limited by frame budget, executed after higher priorities.
local schedulerQueue = { [1] = Queue.new(), [2] = Queue.new(), [3] = Queue.new() }

--- Adds a task to the scheduler.
function scheduler.addTask(task: () -> (), priority: number?)
	schedulerQueue[priority or 3]:enqueue(task)
end

function scheduler._adjustBudget(workTime: number, dt: number)
	local targetBudget = budget

    if dt > (1/60) + 0.001 then
        targetBudget = 0.0005 
    elseif workTime >= budget * 0.95 then
        targetBudget = 0.010 
    else
        targetBudget = 0.002
    end

    budget = budget + (targetBudget - budget) * smoothingFactor
end

--- Main update loop. Processes tasks based on priority and frame budget.
function scheduler.Update(dt)
	local frameStart = os.clock()
	local tasksThisFrame = 0
	local totalExecutionTime = 0
	local overran = false
	local frameErrorCount = 0
	local framePriorityCounts = { [1] = 0, [2] = 0, [3] = 0 }
	local frameMaxTask = 0

	for priority = 1, 3 do
		while not schedulerQueue[priority]:isEmpty() do
			local currentTime = os.clock()

			if priority > 1 and (currentTime - frameStart) > budget then
				overran = true
				break
			end

			local scheduledTask = schedulerQueue[priority]:dequeue()

			local taskStart = os.clock()
			local success, err = pcall(scheduledTask)
			local taskEnd = os.clock()
			local duration = taskEnd - taskStart

			tasksThisFrame += 1
			totalExecutionTime += duration
			framePriorityCounts[priority] += 1

			if duration > frameMaxTask then
				frameMaxTask = duration
			end
			if not success then
				frameErrorCount += 1
				warn(err)
			end
		end
		if overran then
			break
		end
	end

	local actualTimeSpent = os.clock() - frameStart
    scheduler._adjustBudget(actualTimeSpent, dt)

	return {
		processed = tasksThisFrame,
		execTime = totalExecutionTime,
		didOverrun = overran,
		frameTotalTime = os.clock() - frameStart,
		priorityCounts = framePriorityCounts,
		errors = frameErrorCount,
		maxTask = frameMaxTask,
	}
end

-- accumulating variables for metrics throughout the hearbeat profiled frames.
function scheduler._accumulateMetrics(metrics: TaskMetrics, frameData: any)
	metrics.totalProcessed += frameData.processed
	metrics.lastFrameProcessed = frameData.processed
	metrics.errorCount += frameData.errors

	local utilization = (frameData.frameTotalTime / budget) * 100
	metrics.budgetUtilization = utilization
	if utilization > metrics.peakUtilization then
		metrics.peakUtilization = utilization
	end
	if frameData.didOverrun then
		metrics.budgetOverrunCount += 1
	end

	local currentBacklog = 0
	for i = 1, 3 do
		currentBacklog += schedulerQueue[i]:size()
		metrics.priorityDistribution[i] += frameData.priorityCounts[i]
	end
	metrics.activeBacklog = currentBacklog

	if frameData.processed > 0 then
		local frameAvg = frameData.execTime / frameData.processed

		if frameData.maxTask > metrics.maxTaskTime then
			metrics.maxTaskTime = frameData.maxTask
		end

		local delta = frameAvg - metrics.averageTaskTime
		metrics.averageTaskTime += delta / (metrics.totalProcessed / (frameData.processed or 1))
		local delta2 = frameAvg - metrics.averageTaskTime
		metrics.m2 += delta * delta2
		metrics.variance = metrics.m2 / (metrics.totalProcessed > 1 and metrics.totalProcessed or 1)
	end
end

-- a function to run a async review that works on top of the current scheduler work.
function scheduler.fireQuickReview(frames: number)
	if isProfiling then
		return
	end
	isProfiling = true
	profilingFramesLeft = frames or 60

	currentSessionMetrics = {
		totalProcessed = 0,
		lastFrameProcessed = 0,
		activeBacklog = 0,
		budgetUtilization = 0,
		errorCount = 0,
		averageTaskTime = 0,
		maxWaitTime = 0,
		maxTaskTime = 0,
		budgetOverrunCount = 0,
		priorityDistribution = { [1] = 0, [2] = 0, [3] = 0 },
		peakUtilization = 0,
		variance = 0,
		m2 = 0,
		memoryUsageKB = gcinfo(),
		memoryDeltaKB = 0,
		sessionStartTime = os.clock(),
	}
end

-- internal function that basically returns the data
function scheduler._finalizeProfiling(data: TaskMetrics)
	data.variance = data.m2 / (data.totalProcessed > 1 and data.totalProcessed or 1)
	data.memoryDeltaKB = gcinfo() - data.memoryUsageKB

	scheduler.LastReport = data
	isProfiling = false
end

-- return the state of profiling.
function scheduler.isProfiling(): boolean
	return isProfiling
end

-- main Heartbeat function
RunService.Heartbeat:Connect(function(dt)
	local frameData = scheduler.Update(dt)

	if profilingFramesLeft > 0 and currentSessionMetrics then
		scheduler._accumulateMetrics(currentSessionMetrics, frameData)
		profilingFramesLeft -= 1

		if profilingFramesLeft <= 0 then
			local finalData = currentSessionMetrics
			currentSessionMetrics = nil

			scheduler.addTask(function()
				scheduler._finalizeProfiling(finalData)
			end, 3)
		end
	end
end)

return scheduler
