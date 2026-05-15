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