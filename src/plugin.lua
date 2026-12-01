-- SPDX-License-Identifier: MIT
-- DLSS 5 runtime companion for PBS Studio (schema v5 script plugin).
--
-- The plugin verifies the NVIDIA DLSS 5 "Neural Rendering" runtime package
-- (nvngx_dlssnr.dll) that the operator points it at and, on a host that exposes
-- the native enhancement hook, turns the pass on. It never loads, maps or
-- executes the library itself: only PBS Studio's signed helper does that.
-- Style, intensity and detail stay in PBS Studio's Image quality page.

local DEFAULT_PATH = [[C:\Program Files\NVIDIA Corporation\DLSS\nvngx_dlssnr.dll]]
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
  local filename = string.match(path or "", "[^\\/]+$") or ""
  local named = string.lower(filename) == "nvngx_dlssnr.dll"
  local report = {
    exists = (info.exists and info.regular and named) or false,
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
    return "No verified DLSS 5 runtime yet. Point PBS Studio at nvngx_dlssnr.dll."
  end
  return "DLSS 5 runtime " .. state("runtime_version", "?") .. " - " ..
         human_size(state("runtime_size", 0))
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
  -- Enabling is one click: verify the current path automatically instead of
  -- making the operator press a separate check button first.
  if enabled and state("runtime_ok", 0) ~= 1 then
    local report = verify(runtime)
    if report == nil or not report.exists then
      return false, "runtime"
    end
  end
  local ok, applied = pcall(pbs.enhancement.dlss5, {
    enabled = enabled,
    runtime = runtime,
  })
  if not ok or not applied then
    return false, "host"
  end
  pbs.store.set("host_enabled", enabled and 1 or 0)
  return true
end

pbs.ui.panel("dlss5", "DLSS 5 runtime", function()
  local status = enhancement_status()
  local active = status ~= nil and status.active
  local verified = state("runtime_ok", 0) == 1
  if active then
    pbs.ui.badge("DLSS 5 active in PBS Studio", "good")
  elseif verified then
    pbs.ui.badge("Runtime ready", "info")
  else
    pbs.ui.badge("Runtime not verified", "warn")
  end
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
  pbs.ui.note("Absolute path only. The plugin reads size and SHA-256; it never loads the library.")

  if HOST_ENHANCEMENT then
    if status == nil then
      pbs.ui.badge("Grant api.enhancement to control the native pass", "warn")
    else
      if status.detail ~= nil and status.detail ~= "" then
        pbs.ui.note(status.detail)
      end
      local label = status.active and "Re-apply to PBS Studio" or "Enable DLSS 5"
      if pbs.ui.button("apply", label) then
        local applied, reason = apply(true)
        if applied then
          pbs.notify("DLSS 5", status.active and "Updated in PBS Studio." or "Enabled in PBS Studio.")
        elseif reason == "runtime" then
          pbs.notify("DLSS 5", "Runtime not found; check the path.")
        else
          pbs.notify("DLSS 5", "PBS Studio refused the setting.")
        end
      end
      if status.active and pbs.ui.button("disable", "Disable in PBS Studio") then
        apply(false)
        pbs.notify("DLSS 5", "Disabled in PBS Studio.")
      end
    end
    pbs.ui.note("Style, intensity and detail are tuned in Image quality. Frame generation can stay on.")
  else
    pbs.ui.note("This PBS Studio build has no native enhancement hook. The plugin verifies the runtime only.")
  end

  if verified and pbs.metric("console.connected") ~= true then
    pbs.ui.badge("No console connected: DLSS 5 starts with the next stream.", "info")
  end

  pbs.ui.separator()
  pbs.ui.note("Experimental: video has no motion vectors or depth, so text/HUD changes and motion ghosting are expected. On Vulkan the pass uses a Direct3D 11 interop bridge, which adds copies and latency.")
  if pbs.ui.button("reset", "Reset runtime check") then
    for _, key in ipairs({ "runtime_ok", "runtime_version", "runtime_size",
                           "runtime_sha256", "checks", "host_enabled" }) do
      pbs.store.set(key, nil)
    end
    pbs.notify("DLSS 5", "Runtime check cleared.")
  end
end, "Verifies the NVIDIA DLSS 5 runtime package and enables the host's native pass.")

if select("#", pbs.api_version) > 0 and pbs.api_version ~= 2 then
  pbs.log("error", "This plugin expects script API 2 (" .. PERMISSION_HINT .. ")")
end
