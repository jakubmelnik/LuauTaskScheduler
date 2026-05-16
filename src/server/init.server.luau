local function heavyTask(id)
    local sum = 0
    for i = 1, 10000 do
        sum += math.sqrt(i) * math.sin(i)
    end
end

-- delay to see the lag
task.wait(2)

local start = os.clock()
for i = 1, 20000 do -- 20,000 tasks at once
    heavyTask(i)
end
print("without scheduler: ", os.clock() - start, "s")

-- scheduler
local scheduler = require(script.scheduler)
scheduler.fireQuickReview(1500)
local start = os.clock()

for i = 1, 20000 do 
    scheduler.addTask(function()
        heavyTask(i)
    end, 3)
end

-- to get the actual time we need to add one more task after the loop ends.
scheduler.addTask(function()
    print("with scheduler: ", os.clock() - start, "s")
    
end, 3)

print("Queued in: ", os.clock() - start, "s")

while scheduler.isProfiling() do
        task.wait()
    end
print(scheduler.LastReport)

local leakStorage = {}

local function leakyTask(id)
    local dataChunk = {}
    for i = 1, 1000 do
        dataChunk[i] = math.random()
    end
    table.insert(leakStorage, dataChunk)
end

scheduler.fireQuickReview(300)

for i = 1, 5000 do
    scheduler.addTask(function()
        leakyTask(i)
    end, 3)
end

while scheduler.isProfiling() do
        task.wait()
    end
print(scheduler.LastReport)