local plugin = dofile("kindle-plugin/tests/board.lua")
local plugin_ui = package.loaded["ui/uimanager"]
local Badge = require("trmnl_sleep_badge")
local count = 0
local function check(value, label) assert(value, label); count = count + 1 end
local fake = {new = function(_, value) return value end}
package.loaded["ui/geometry"] = fake
package.loaded["ui/widget/widget"] = fake
package.loaded["ui/widget/textwidget"] = fake
package.loaded["ui/widget/screensaverwidget"] = fake
package.loaded["ui/font"] = {getFace = function(_, _, size) return {size=size} end}
local text, bitmap_frees, mask_fills
package.loaded["ui/widget/container/framecontainer"] = {new = function(_, options)
    check(options.bordersize==0,"battery and warning text have no surrounding border")
    check(options.background==nil and options.padding==0,"battery text has no rectangular background or padding")
    check(options[1].face.size==11,"battery text uses the smaller font")
    check(options[1].fgcolor==255,"battery text is rendered as a mask")
    text = options[1].text
    return {getSize = function() return {w=80,h=30} end,paintTo=function() end,free=function() end}
end}
package.loaded["ffi/blitbuffer"] = {COLOR_BLACK=0,COLOR_WHITE=255,TYPE_BB8=1,new=function()
    return {getWidth=function() return 80 end,getHeight=function() return 30 end,
        fill=function(_,color) check(color==0,"transparent mask is initialized without a white fill");mask_fills=mask_fills+1 end,
        free=function() bitmap_frees=bitmap_frees+1 end}
end}
local device={screen={getWidth=function() return 1236 end,getHeight=function() return 1648 end,
    scaleBySize=function(_,n) return n end},
    getPowerDevice=function() return {invalidateCapacityCache=function() end,getCapacity=function() return 87 end} end}

local cases={
    {read=function() return false end, state="off", label="87"},
    {read=function() return true end, state="on", label="87 !"},
    {read=function() return nil end, state="unknown", label="87 !"},
    {read=function() error("radio query failed") end, state="unknown", label="87 !"},
    {read=function() return false end, state="off", label="87", missing_image=true},
    {read=function() return false end, state="off", label="87", redraw_failed=true},
    {read=function() return true end, state="on", label="87 !", hidden=true},
}
for _, test in ipairs(cases) do
    local events, result, reads = {}, {}, 0
    local cached_image={}
    plugin.image_widget=cached_image
    if test.missing_image then plugin.image_widget=nil end
    local shown
    bitmap_frees,mask_fills=0,0
    local ui={setDirty=function(_,widget,refresh)
        if test.redraw_failed then error("paint queue failed") end
        check(widget==cached_image and refresh=="ui","repaint targets existing local board without a blank fill")
        events[#events+1]="board_dirty"
    end,show=function(_,widget) shown=widget;events[#events+1]="screensaver_show" end,
        close=function(_,widget) widget.widget:free() end}
    package.loaded["ui/uimanager"]=ui
    local ss={show=function() error("unexpected fallback") end,close=function() end}
    package.loaded["ui/screensaver"]=ss
    local owner={active=true,logger={warn=function() end},
        network={isWifiOn=function() reads=reads+1;return test.read() end},
        mark=function(_,key,value) result[key]=value end,
        cancel=function() error("unexpected loop cancellation") end}
    local badge=Badge:new{owner=owner,device=device,ui=ui,hidden=test.hidden,angle=function() return 0 end,
        restore_screen=function() return plugin:prepareSleepDisplay() end}
    badge:install();ss:show()
    check(shown and owner.active and reads==1,"sleep overlay reads radio once without new polling or stopping the loop")
    check(text==test.label and result.sleep_wifi_state==test.state,"number or warning reflects fresh radio state")
    local expected=test.redraw_failed and "failed" or (test.missing_image and "skipped" or "queued")
    check(result.sleep_screen_restore==expected,"log distinguishes queued, skipped, and failed; never claims icon removed")
    check(events[#events]=="screensaver_show" and (expected~="queued" or events[1]=="board_dirty"),
        "board is marked dirty before the normal screensaver refresh")
    local blits=0
    shown.widget:paintTo({colorblitFrom=function(_,_,x,y,_,_,_,_,color)
        check(x==1152 and y==1614 and color==0,"transparent text is painted four pixels from the lower-right corner")
        blits=blits+1
    end},0,0)
    check(blits==(test.hidden and 0 or 1),"user-hidden badge remains hidden while redraw and diagnostics still run")
    check(mask_fills==1,"one transparent mask is prepared per sleep display")
    badge:uninstall()
    check(bitmap_frees==1,"overlay bitmap is released on exit")
end

-- Whole power-saving rounds against KOReader's refresh rules: one full refresh each.
local model=dofile("kindle-plugin/tests/ui_model.lua").new()
for _,name in ipairs({"show","close","setDirty","broadcastEvent","nextTick"}) do
    plugin_ui[name]=function(_,...) return model[name](model,...) end
end
package.loaded["ui/uimanager"]=plugin_ui
package.loaded["ui/event"]={new=function(_,name) return name end}
local base=package.loaded["ui/widget/screensaverwidget"]
package.loaded["ui/widget/screensaverwidget"]={new=function(_,w)
    w.onCloseWidget=function() plugin_ui:setDirty(nil,"full");plugin_ui:broadcastEvent("OutOfScreenSaver");package.loaded["ui/screensaver"]:cleanup() end
    return w
end}
local cleanups=0
local core={show=function() end,close=function() end,cleanup=function(s) s.screensaver_widget=nil;cleanups=cleanups+1 end}
package.loaded["ui/screensaver"]=core
local dev=package.loaded.device
dev.isTouchDevice=function() return false end
dev.hasKeys=function() return false end
dev.screen.getWidth=function() return 1236 end
dev.screen.getHeight=function() return 1648 end
local renders,downloads=0,0
package.loaded["ui/renderimage"].renderImageFile=function() renders=renders+1;return not plugin.render_fails and {} or nil end
local files={}
plugin.downloadImage=function(_,_,path) downloads=downloads+1;files[path]=true;return true end
package.loaded.socketutil={set_timeout=function() end}
package.loaded.datastorage.getDataDir=function() return "/fixture" end
local open,rename,remove=io.open,os.rename,os.remove
io.open=function(path) return files[path] and {close=function() end} or nil end
os.rename=function(from,to) files[to]=files[from];files[from]=nil;return true end
os.remove=function(path) files[path]=nil;return true end
package.loaded.logger.err=function() end
local filename="one.png"
plugin.fetchScreenMetadata=function() return {image_url="https://example.invalid/i.png",filename=filename} end
local marks={}
local function mark(key) marks[key]=true end
plugin.image_widget,plugin.last_image_path=nil,nil
plugin.settings.refresh_type="ui"

local loop_owner={active=true,result={state="connecting"},logger={warn=function() end},mark=function() end,
    network={isWifiOn=function() return false end},cancel=function() error("unexpected loop cancellation") end}
local round_badge=Badge:new{owner=loop_owner,device=device,ui=plugin_ui,angle=function() return 0 end,
    restore_screen=function() return plugin:prepareSleepDisplay() end}
round_badge:install()
-- Same order as Kindle:outofScreenSaver: a truthy close adds its own full refresh.
local function wake(state)
    loop_owner.result.state=state
    if core:close() then plugin_ui:nextTick(function() plugin_ui:setDirty("all","full") end) end
    return model:take()
end
local function fetch() local ok=plugin:performRtcFetch(mark,true);return ok,model:take() end
local function sleep() loop_owner.result.state="armed";core:show();return model:take() end

local ok,seen=fetch()
check(ok==true and seen=="" and plugin.image_widget,"quiet fetch paints the image without a panel refresh")
check(sleep()=="full","sleep entry is one full refresh, merged with the board redraw")
for i=1,12 do
    filename="round-" .. i .. ".png"
    cleanups=0;model.events={}
    check(wake("waking")=="","automatic wake has no refresh, not even UIManager's fallback partial")
    check(cleanups==1 and #model.events==1 and model.events[1]=="OutOfScreenSaver","automatic wake keeps the stock cleanup and event")
    ok,seen=fetch()
    check(ok==true and seen=="","new image is not refreshed before sleep")
    check(sleep()=="full","each round has exactly one full refresh")
end
cleanups=0
check(wake("armed"):find("full",1,true) and cleanups==1,"manual wake keeps the stock full refresh")
check(sleep()=="full","sleep after a manual wake is refreshed")

-- Unchanged image: no download or render, but the panel is still refreshed.
wake("waking")
local d,r,widget=downloads,renders,plugin.image_widget
marks={}
ok,seen=fetch()
check(ok==true and seen=="" and downloads==d and renders==r and plugin.image_widget==widget,"unchanged image skips download and render")
check(marks.image_reused_at and marks.displayed_at and not marks.downloaded_at,"reuse is recorded without claiming a download")
check(sleep()=="full","unchanged image still gets the sleep refresh that clears the airplane icon")
check(plugin:performRtcFetch(mark)==true and downloads==d and model:take()=="ui","always-on mode refreshes an unchanged image")
files[plugin.last_image_path]=nil
check(plugin:performRtcFetch(mark,true)==true and downloads==d+1,"missing cache file is downloaded again")
model:take()
plugin_ui:close(plugin.image_widget);plugin.image_widget=nil;model:take()
r=renders
check(plugin:performRtcFetch(mark,true)==true and downloads==d+1 and renders==r+1,"closed board is rendered from cache without a download")
filename="broken.png";plugin.render_fails=true
local shown_name=plugin.rtc_image_filename
check(plugin:performRtcFetch(mark,true)=="render_failed" and plugin.rtc_image_filename==shown_name,"failed render never records the filename")
plugin.render_fails=nil;d=downloads
check(plugin:performRtcFetch(mark,true)==true and downloads==d+1 and plugin.rtc_image_filename=="broken.png","image that failed to render is downloaded next round")
filename=nil
plugin:performRtcFetch(mark,true);d=downloads;plugin:performRtcFetch(mark,true)
check(downloads==d+1,"response without a filename is never treated as unchanged")
filename="manual.png";plugin:performRtcFetch(mark,true)
plugin.showProgress=function() end
plugin:downloadImageIfNeeded({filename="other.png",image_url="https://example.invalid/i.png"})
check(plugin.rtc_image_filename==nil,"manual download invalidates the RTC cache name")
-- Stopping between the quiet draw and sleep must not leave the old image visible.
filename="stop.png";plugin:performRtcFetch(mark,true);model:take()
plugin.rtc_loop.on_stopped()
check(model:take()=="ui","stopping before sleep shows the quietly drawn image")
plugin.rtc_loop.on_stopped()
check(model:take()=="","nothing extra is refreshed when no quiet image is pending")
io.open,os.rename,os.remove=open,rename,remove
round_badge:uninstall()
package.loaded["ui/widget/screensaverwidget"]=base
print("PASS: " .. count .. " sleep display 1.0.1 checks + prior regression")
