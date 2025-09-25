-- =================================================================
-- Daily Keystroke Counter (V8.1 - 调试增强版)
-- By Gemini
--
-- V8.1 更新:
-- 1. [调试] 引入 hs.logger，在所有关键函数和逻辑点添加详细的日志输出。
-- 2. [健壮性] 使用 pcall (protected call) 安全包装了 `json.decode` 和 `hs.application.frontmostApplication` 调用，防止因意外错误导致整个脚本崩溃。
-- 3. [修正] 规范了 hs.notify 的调用方式，确保通知横幅能正确显示。
-- =================================================================

-- --- 1. 初始化与数据加载 ---
local json = require("hs.json")
local dataFile = os.getenv("HOME") .. "/.hammerspoon/keystroke_stats.jsonl"

-- [调试] 创建一个专用的 logger 实例
local log = hs.logger.new("keylens", "info")

log.i("--- Keylens 脚本开始加载 ---")

-- [新数据结构] 只保留当日总览和当前分钟的缓冲区
local dailySummary = { totalKeystrokes = 0, totalMouseClicks = 0 }
local currentMinute = os.date("%H:%M")
local currentMinuteData = nil -- 在首次活动时创建

-- [新功能] 将完成的分钟数据追加写入文件
local function flushMinuteDataToFile()
  if not currentMinuteData then
    log.i("flushMinuteDataToFile: 缓冲区为空，无需写入。")
    return
  end
  
  log.i(string.format("flushMinuteDataToFile: 正在将分钟 %s 的数据写入文件...", currentMinute))
  
  local lineData = {
    date = os.date("%Y-%m-%d"),
    minute = currentMinute,
    summary = currentMinuteData.summary,
    apps = currentMinuteData.apps
  }
  
  local jsonString, err = json.encode(lineData)
  if err then
    log.e("flushMinuteDataToFile: JSONL 编码失败: " .. tostring(err))
    return
  end

  local file, openErr = io.open(dataFile, "a")
  if not file then
    log.e("flushMinuteDataToFile: 打开文件追加失败: " .. tostring(openErr))
    return
  end
  
  file:write(jsonString .. "\n")
  file:close()
  log.i("flushMinuteDataToFile: 数据成功写入。")
end

-- [逻辑重构 & 健壮性增强] 启动时通读文件，累加当日总览
local function loadData()
  log.i("loadData: 开始加载历史数据以恢复当日总览...")
  local file = io.open(dataFile, "r")
  if file then
    local today_str = os.date("%Y-%m-%d")
    local lineNum = 0
    for line in file:lines() do
      lineNum = lineNum + 1
      if #line > 0 then
        -- [健壮性] 使用 pcall 安全地解码 JSON
        local ok, decoded = pcall(json.decode, line)
        if ok then
          if decoded and decoded.date == today_str then
            dailySummary.totalKeystrokes = dailySummary.totalKeystrokes + (decoded.summary.totalKeystrokes or 0)
            dailySummary.totalMouseClicks = dailySummary.totalMouseClicks + (decoded.summary.totalMouseClicks or 0)
          end
        else
          log.w(string.format("loadData: 解析第 %d 行失败: %s", lineNum, tostring(decoded))) -- `decoded` 在失败时是错误信息
        end
      end
    end
    file:close()
    log.i(string.format("loadData: 当日总览恢复完成。按键:%d, 点击:%d", dailySummary.totalKeystrokes, dailySummary.totalMouseClicks))
    
    -- [修正] 规范化通知
    local notification = hs.notify.new({title="Keylens 已加载", informativeText=string.format("已恢复当日总览\n按键: %d | 点击: %d", dailySummary.totalKeystrokes, dailySummary.totalMouseClicks)})
    notification:send()
  else
    log.i("loadData: 统计文件不存在，将自动创建。")
    local notification = hs.notify.new({title="Keylens 已启动", informativeText="将开始记录您的键鼠活动。"})
    notification:send()
  end
end

loadData()


-- --- 2. 菜单栏显示 ---
local menubarCounter = hs.menubar.new()
function updateMenubarTitle()
    menubarCounter:setTitle(string.format("⌨️ %d | 🖱️ %d", dailySummary.totalKeystrokes, dailySummary.totalMouseClicks))
end
function showStatsMenu()
    return { { title = "查看统计文件", fn = function() hs.open(dataFile) end } }
end
menubarCounter:setTooltip("Keylens: 今日详细按键与点击统计")
menubarCounter:setMenu(showStatsMenu)
updateMenubarTitle()
log.i("菜单栏已创建并更新。")


-- --- 3. 核心统计逻辑 (缓冲区模式) ---
local keycodes = require("hs.keycodes")
local keymap = keycodes.map

-- --- 3. 监听键盘和鼠标事件 (健壮性增强) ---
function processEvent(eventType, keyName)
    log.i(string.format("processEvent 被调用: eventType=%s, keyName=%s", eventType, keyName or "nil"))
    
    -- [健壮性] 安全地获取当前应用名称
    local app, appName
    local ok = pcall(function()
        app = hs.application.frontmostApplication()
        if app then
            appName = app:name()
        else
            appName = "Unknown"
        end
    end)
    if not ok then
        appName = "ErrorApp"
        log.w("processEvent: 获取最前应用失败。")
    end
    
    log.i(string.format("processEvent: 当前应用=%s", appName))

    local currentTime = os.date("%H:%M")
    log.i(string.format("processEvent: 当前时间=%s, 缓存分钟=%s", currentTime, currentMinute))
    
    if currentMinute ~= currentTime then
        log.i(string.format("processEvent: 进入新的分钟 %s (之前是 %s)，准备刷写数据。", currentTime, currentMinute))
        flushMinuteDataToFile()
        currentMinute = currentTime
        currentMinuteData = nil
    end
    
    if not currentMinuteData then
        log.i("processEvent: 当前分钟缓冲区为空，正在初始化...")
        currentMinuteData = {
            date = os.date("%Y-%m-%d"),
            minute = currentTime,
            summary = { totalKeystrokes = 0, totalMouseClicks = 0 },
            apps = {}
        }
        log.i("processEvent: 分钟缓冲区初始化完成")
    end
    
    if not currentMinuteData.apps[appName] then
        currentMinuteData.apps[appName] = { keystrokes = 0, mouseClicks = 0, keys = {} }
        log.i(string.format("processEvent: 为应用 %s 创建新的统计记录", appName))
    end
    
    if eventType == "key" then
        currentMinuteData.summary.totalKeystrokes = currentMinuteData.summary.totalKeystrokes + 1
        currentMinuteData.apps[appName].keystrokes = currentMinuteData.apps[appName].keystrokes + 1
        dailySummary.totalKeystrokes = dailySummary.totalKeystrokes + 1
        log.i(string.format("processEvent: 键盘事件处理完成，当前总按键=%d", dailySummary.totalKeystrokes))
        
        if keyName then
            if type(currentMinuteData.apps[appName].keys) == "table" then
                if not currentMinuteData.apps[appName].keys[keyName] then
                    currentMinuteData.apps[appName].keys[keyName] = 0
                end
                currentMinuteData.apps[appName].keys[keyName] = currentMinuteData.apps[appName].keys[keyName] + 1
            end
        end
    elseif eventType == "mouse" then
        currentMinuteData.summary.totalMouseClicks = currentMinuteData.summary.totalMouseClicks + 1
        currentMinuteData.apps[appName].mouseClicks = currentMinuteData.apps[appName].mouseClicks + 1
        dailySummary.totalMouseClicks = dailySummary.totalMouseClicks + 1
        log.i(string.format("processEvent: 鼠标事件处理完成，当前总点击=%d", dailySummary.totalMouseClicks))
    end
    
    updateMenubarTitle()
    log.i("processEvent: 菜单栏标题已更新")
end

-- 重启监听器的函数
function restartEventTaps()
    log.w("restartEventTaps: 正在尝试重启键鼠监听器...")
    if keyListener then
        keyListener:stop()
        log.i("restartEventTaps: 旧的键盘监听器已停止。")
    end
    if mouseListener then
        mouseListener:stop()
        log.i("restartEventTaps: 旧的鼠标监听器已停止。")
    end
    
    -- 重新创建监听器
    keyListener = hs.eventtap.new({hs.eventtap.event.types.keyDown}, function(e) 
        processEvent("key", keymap[e:getKeyCode()] or "unknown_key") 
        return false
    end)
    
    mouseListener = hs.eventtap.new({hs.eventtap.event.types.leftMouseDown, hs.eventtap.event.types.rightMouseDown}, function() 
        processEvent("mouse") 
        return false
    end)
    
    keyListener:start()
    mouseListener:start()
    
    log.i("restartEventTaps: 新的键鼠监听器已创建并启动。")
    local notification = hs.notify.new({title="Keylens Watchdog", informativeText="监听器已成功重启。"})
    notification:send()
end

-- 创建初始监听器
log.i("正在创建初始键鼠监听器...")
local keyListener = hs.eventtap.new({hs.eventtap.event.types.keyDown}, function(e) 
    log.i("keyListener: 检测到键盘按下事件")
    processEvent("key", keymap[e:getKeyCode()] or "unknown_key") 
    return false
end)

local mouseListener = hs.eventtap.new({hs.eventtap.event.types.leftMouseDown, hs.eventtap.event.types.rightMouseDown}, function() 
    log.i("mouseListener: 检测到鼠标点击事件")
    processEvent("mouse") 
    return false
end)

keyListener:start()
mouseListener:start()
log.i("初始键鼠监听器已启动。")

-- 添加监听器状态检查
log.i(string.format("keyListener 启用状态: %s", tostring(keyListener:isEnabled())))
log.i(string.format("mouseListener 启用状态: %s", tostring(mouseListener:isEnabled())))


-- --- 4. 午夜重置 与 "看门狗" ---
function midnightReset()
  log.i("midnightReset: 午夜重置任务执行...")
  flushMinuteDataToFile() -- 将当天的最后一分钟数据写入
  -- 重置当日总览
  dailySummary = { totalKeystrokes = 0, totalMouseClicks = 0 }
  currentMinuteData = nil
  currentMinute = os.date("%H:%M")
  updateMenubarTitle()
  
  local notification = hs.notify.new({title="Keylens", informativeText="新的一天，数据已重置！"})
  notification:send()
  
  -- 再次设置第二天的午夜定时器
  hs.timer.doAfter(24 * 60 * 60, midnightReset)
  log.i("midnightReset: 已设置 24 小时后的下一次重置。")
end

-- 设置午夜重置定时器
log.i("正在设置午夜重置定时器...")
local t = os.date("*t")
local tomorrow = os.time({year=t.year,month=t.month,day=t.day+1,hour=0,min=0,sec=0})
local secondsToMidnight = tomorrow - os.time()
hs.timer.doAfter(secondsToMidnight, midnightReset)
log.i(string.format("午夜重置定时器已设置，将在 %d 秒后执行。", secondsToMidnight))

-- 系统睡眠/唤醒监听
log.i("正在启动系统睡眠/唤醒监听器...")
local caffeineWatcher = hs.caffeinate.watcher.new(function(eventType)
    if eventType == hs.caffeinate.watcher.systemDidWake then
        log.w("caffeineWatcher: 检测到系统从睡眠中唤醒。")
        hs.timer.doAfter(2, function()  -- 延迟2秒确保系统完全唤醒
            log.i("caffeineWatcher: 延迟2秒后，准备重启监听器。")
            restartEventTaps()
            local notification = hs.notify.new({title="Keylens", informativeText="系统唤醒，监听器已重启。"})
            notification:send()
        end)
    end
end)
caffeineWatcher:start()

-- 定时看门狗 - 每5分钟检查监听器状态
log.i("正在启动 5 分钟定时看门狗...")
local watchdogTimer = hs.timer.new(300, function()
    log.i("watchdogTimer: 正在检查监听器状态...")
    local needsRestart = false
    if keyListener and not keyListener:isEnabled() then
        log.w("watchdogTimer: 检测到键盘监听器已停止！")
        needsRestart = true
    end
    if mouseListener and not mouseListener:isEnabled() then
        log.w("watchdogTimer: 检测到鼠标监听器已停止！")
        needsRestart = true
    end
    
    if needsRestart then
        local notification = hs.notify.new({title="Keylens Watchdog", informativeText="检测到监听器中断，正在重启..."})
        notification:send()
        restartEventTaps()
    else
        log.i("watchdogTimer: 监听器状态正常。")
    end
end)
watchdogTimer:start()

-- 在脚本末尾添加调试函数
function debugEventTaps()
    log.i("=== 事件监听器调试信息 ===")
    log.i("keyListener 存在: " .. tostring(keyListener ~= nil))
    log.i("keyListener 启用: " .. tostring(keyListener and keyListener:isEnabled()))
    log.i("mouseListener 存在: " .. tostring(mouseListener ~= nil))
    log.i("mouseListener 启用: " .. tostring(mouseListener and mouseListener:isEnabled()))
    log.i("辅助功能权限: " .. tostring(hs.accessibilityState()))
    log.i("当日总按键: " .. dailySummary.totalKeystrokes)
    log.i("当日总点击: " .. dailySummary.totalMouseClicks)
    log.i("当前分钟: " .. currentMinute)
    log.i("缓冲区存在: " .. tostring(currentMinuteData ~= nil))
end

-- 每30秒调用一次调试函数
local debugTimer = hs.timer.new(30, debugEventTaps)
debugTimer:start()
log.i("调试定时器已启动，每30秒输出一次状态信息")

log.i("--- Keylens 脚本加载完成 ---")
local notification = hs.notify.new({title="Keylens", informativeText="数据统计脚本已启动！"})
notification:send()