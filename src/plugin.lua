-- SPDX-License-Identifier: MIT
-- DLSS 5 runtime companion for PBS Studio (schema v5 script plugin).
--
-- The plugin verifies the NVIDIA DLSS 5 "Neural Rendering" runtime package
-- (nvngx_dlssnr.dll) that the operator points it at, remembers the operator's
-- upscaling preferences and, on a host that exposes the native enhancement
-- hook, turns the pass on and tunes it. It never loads, maps or executes the
-- library itself: only PBS Studio's signed helper does that.

local DEFAULT_PATH = [[C:\Program Files\NVIDIA Corporation\DLSS\nvngx_dlssnr.dll]]
local MODES = { "Natural", "Cinematic", "Detail" }
local PERMISSION_HINT = "Grant runtime.script, api.host, api.store, api.ui, api.file and api.enhancement."
local HOST_ENHANCEMENT = pbs.enhancement ~= nil and pbs.enhancement.dlss5 ~= nil

local function state(key, fallback)
  local value = pbs.store.get(key)
  if value == nil then
    return fallback
  end
  return value
end

local function detect_version(path)
  local version = string.match(path or "", "(%d+%.%d+%.%d+)")
  if version == nil then
    return "not in the file name"
  end
  return version
end

local function human_size(bytes)
  if bytes >= 1024 * 1024 then
    return string.format("%.1f MiB", bytes / (1024 * 1024))
  end
  if bytes >= 1024 then
    return string.format("%.1f KiB", bytes / 1024)
  end
  return tostring(bytes) .. " bytes"
end

local function verify(path)
  local ok, info = pcall(pbs.file.probe, path, true)
  if not ok or info == nil then
    pbs.log("warn", "The runtime path could not be read.")
    return nil
  end
  local report = {
    exists = info.exists and info.regular or false,
    size = info.size or 0,
    sha256 = info.sha256 or "",
    version = detect_version(path),
  }
  pbs.store.set("runtime_ok", report.exists and 1 or 0)
  pbs.store.set("runtime_version", report.version)
  pbs.store.set("runtime_size", report.size)
  pbs.store.set("runtime_sha256", report.sha256)
  pbs.store.set("checks", state("checks", 0) + 1)
  return report
end

local function summary()
  if state("runtime_ok", 0) ~= 1 then
    return "No verified DLSS 5 runtime yet. Point PBS Studio at nvngx_dlssnr.dll and verify it once."
  end
  return "DLSS 5 runtime " .. state("runtime_version", "?") .. " - " ..
         human_size(state("runtime_size", 0))
end

local function percent_value(key, fallback)
  return state(key, math.floor(fallback * 100)) / 100
end

local function store_percent(key, value)
  pbs.store.set(key, math.floor(value * 100 + 0.5))
end

local function enhancement_status()
  if not HOST_ENHANCEMENT then
    return nil
  end
  local ok, value = pcall(pbs.enhancement.status)
  if not ok then
    return nil
  end
  return value
end

local function apply(enabled)
  if not HOST_ENHANCEMENT then
    pbs.log("warn", "This PBS Studio build has no native enhancement hook.")
    return false, "host"
  end
  local runtime = state("path", DEFAULT_PATH)
  if enabled and state("runtime_ok", 0) ~= 1 then
    pbs.log("warn", "Verify the DLSS 5 runtime package before applying it.")
    return false, "verify"
  end
  local ok, applied = pcall(pbs.enhancement.dlss5, {
    enabled = enabled,
    style = state("mode", 0),
    intensity = percent_value("intensity", 1.0),
    local_tone = percent_value("local_tone", 1.0),
    local_structure = percent_value("local_structure", 1.0),
    skin = percent_value("skin", -1.0),
    runtime = runtime,
  })
  if not ok or not applied then
    return false, "host"
  end
  pbs.store.set("host_enabled", enabled and 1 or 0)
  return true
end

pbs.ui.panel("dlss5", "DLSS 5 runtime", function()
  local verified = state("runtime_ok", 0) == 1
  pbs.ui.badge(verified and "Runtime package verified" or "Runtime package not verified",
               verified and "good" or "warn")
  pbs.ui.text(summary())

  pbs.ui.metric("stream.resolution", "Stream")
  pbs.ui.metric("stream.decoder", "Decoder")
  pbs.ui.metric("graphics.device", "Graphics device")
  pbs.ui.metric("stream.enhancement_ms", "Native enhancement")

  local path = pbs.ui.input("path", "nvngx_dlssnr.dll path", state("path", DEFAULT_PATH))
  if path ~= state("path", DEFAULT_PATH) then
    pbs.store.set("runtime_ok", 0)
    pbs.store.set("runtime_sha256", "")
  end
  pbs.store.set("path", path)
  pbs.ui.note("Absolute path only. The plugin reads the size and SHA-256; it never loads the library.")

  if pbs.ui.button("verify", "Verify DLSS package") then
    local report = verify(path)
    if report == nil then
      pbs.notify("DLSS 5", "That path cannot be read.")
    elseif report.exists then
      pbs.notify("DLSS 5", "Verified " .. report.version .. " - " .. human_size(report.size))
    else
      pbs.notify("DLSS 5", "No regular nvngx_dlssnr.dll at that path.")
    end
  end

  if verified then
    local digest = state("runtime_sha256", "")
    if digest ~= "" then
      pbs.ui.note("SHA-256 " .. string.sub(digest, 1, 32) .. "...")
    end
    pbs.ui.text("Checks performed: " .. state("checks", 0))
  end

  pbs.ui.separator()
  local mode = pbs.ui.combo("mode", "Preferred upscaling mode", MODES, state("mode", 0))
  pbs.store.set("mode", mode)
  local warn = pbs.ui.checkbox("warn_decoder",
      "Warn when the decoder is not a good DLSS candidate",
      state("warn_decoder", 1) == 1)
  pbs.store.set("warn_decoder", warn and 1 or 0)
  pbs.ui.note("Mode: " .. MODES[mode + 1] .. ".")
  pbs.ui.note("Experimental: DLSS 5 expects motion vectors, depth and camera jitter from a game engine. "
              .. "A compressed stream has none, so text and HUDs can change and fast motion can ghost; "
              .. "this is not a PBS Studio defect.")
  pbs.ui.note("On Vulkan, DLSS 5 runs through an experimental Direct3D 11 interop bridge; frame "
              .. "generation can stay on. The bridge adds GPU copies and latency.")
  local intensity = pbs.ui.slider("intensity", "Intensity", 0, 2, 0.05,
      percent_value("intensity", 1.0))
  store_percent("intensity", intensity)
  local local_tone = pbs.ui.slider("local_tone", "Local tone", 0, 2, 0.05,
      percent_value("local_tone", 1.0))
  store_percent("local_tone", local_tone)
  local local_structure = pbs.ui.slider("local_structure", "Local structure", 0, 2, 0.05,
      percent_value("local_structure", 1.0))
  store_percent("local_structure", local_structure)
  local skin = pbs.ui.slider("skin", "Skin structure", -1, 2, 0.05,
      percent_value("skin", -1.0))
  store_percent("skin", skin)

  if HOST_ENHANCEMENT then
    local status = enhancement_status()
    if status == nil then
      pbs.ui.badge("Grant api.enhancement to control the native pass", "warn")
    else
      pbs.ui.badge(status.active and "PBS Studio is applying this pass" or
                    status.available and "Ready in PBS Studio" or "Native pass unavailable",
                  status.active and "good" or status.available and "info" or "warn")
      if status.detail ~= nil and status.detail ~= "" then
        pbs.ui.note(status.detail)
      end
    end
    if pbs.ui.button("apply", "Apply to PBS Studio") then
      local applied, reason = apply(true)
      if applied then
        pbs.notify("DLSS 5", "Applied to PBS Studio.")
      elseif reason == "verify" then
        pbs.notify("DLSS 5", "Verify the runtime package first.")
      else
        pbs.notify("DLSS 5", "PBS Studio refused the setting.")
      end
    end
    if pbs.ui.button("disable", "Turn off in PBS Studio") then
      apply(false)
      pbs.notify("DLSS 5", "Disabled in PBS Studio.")
    end
    pbs.ui.note("Apply sends the verified runtime path to PBS Studio. The host accepts only an absolute "
                .. "nvngx_dlssnr.dll and still owns the NGX session.")
  else
    pbs.ui.note("This PBS Studio build has no native enhancement hook. The plugin verifies the runtime "
                .. "and stores preferences only.")
  end

  if warn and verified and pbs.metric("console.connected") ~= true then
    pbs.ui.badge("No console connected: preferences are stored but unused right now.", "info")
  end

  pbs.ui.separator()
  if pbs.ui.button("streaming", "Open streaming settings") then
    if not pbs.navigate("open.settings.streaming") then
      pbs.notify("DLSS 5", "Streaming settings are not available in this build.")
    end
  end
  if pbs.ui.button("reset", "Forget saved checks") then
    for _, key in ipairs({ "runtime_ok", "runtime_version", "runtime_size",
                           "runtime_sha256", "checks", "host_enabled" }) do
      pbs.store.set(key, nil)
    end
    pbs.notify("DLSS 5", "Saved checks cleared.")
  end
end, "Verifies the NVIDIA DLSS 5 runtime package and configures the host's native pass.")

if select("#", pbs.api_version) > 0 and pbs.api_version ~= 2 then
  pbs.log("error", "This plugin expects script API 2 (" .. PERMISSION_HINT .. ")")
end
