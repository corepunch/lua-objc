-- Figures and wording of a copy. `text` is the app's formatters: `t`, `size`
-- and `duration`. Nothing here reads the app, a file or PhotoKit.
local Compression = {}

Compression.stillExplanation = "Copies keep the current key photo without motion or sound. Originals stay in Photos. Albums and edit history aren’t copied. iCloud photos may download."
Compression.presets = {
    {
        title = "More Detail", symbol = "sparkles",
        photo = "Original Size", video = "Up to 1080p",
        detail = "Full-resolution photos and up to 1080p video",
        photoProgress = "HEIC", videoProgress = "HEVC · up to 1080p",
        insufficient = "This copy would save less than 10%. Try 720p or keep the original.",
    },
    {
        title = "Smaller Size", symbol = "arrow.down.right.and.arrow.up.left",
        photo = "Up to 2560 px", video = "Up to 720p",
        detail = "Photos up to 2560 px and videos up to 720p",
        photoProgress = "HEIC · up to 2560 px", videoProgress = "HEVC · up to 720p",
        insufficient = "This copy would save less than 10%. Keep the original.",
    },
}

function Compression.details(text, item)
    local width, height = item.width or 0, item.height or 0
    local is4K = item.video and math.max(width, height) >= 3840 and math.min(width, height) >= 2160
    local fields = { is4K and "4K" or width .. " × " .. height }
    if item.video then fields[#fields + 1] = text.duration(item.duration or 0) end
    if item.live then fields[#fields + 1] = "Live Photo" end
    if item.favorite then fields[#fields + 1] = "♥" end
    return table.concat(fields, "  ·  ")
end

function Compression.selection(items)
    local converting, known, bytes = #items > 0, 0, 0
    for _, item in ipairs(items) do
        converting = converting and item.live and not item.video
        if item.bytes then
            known = known + 1
            bytes = bytes + item.bytes
        end
    end
    return converting, known, bytes
end

-- Compare only originals with a completed copy. The library size and the
-- bytes actually freed on an iCloud-optimized device are separate quantities.
function Compression.sizes(copies)
    if #copies == 0 then return end
    local originals, compact = 0, 0
    for _, copy in ipairs(copies) do
        if not copy.item.bytes or copy.item.bytes <= 0 then return end
        originals, compact = originals + copy.item.bytes, compact + copy.bytes
    end
    return originals, compact
end

function Compression.comparison(text, copies)
    local originals, compact = Compression.sizes(copies)
    if not originals or compact >= originals then return end
    local percent = math.floor((originals - compact) * 100 / originals)
    return {
        original = text.size(originals), copy = text.size(compact), savings = text.size(originals - compact),
        ratio = compact / originals, percent = percent > 0 and "−" .. percent .. "%" or nil,
    }
end

function Compression.savedMatches(copies, saved)
    if not saved or #copies == 0 or #saved ~= #copies then return false end
    local seen = {}
    for _, copy in ipairs(copies) do seen[copy.id] = true end
    for _, id in ipairs(saved) do
        if type(id) ~= "string" or id == "" or seen[id] then return false end
        seen[id] = true
    end
    return true
end

function Compression.percent(item, bytes)
    return math.floor(100 * ((item.bytes or bytes) - bytes) / math.max(item.bytes or bytes, 1))
end

function Compression.result(text, item, preset, event)
    local t = text.t
    if event.stage == "error" then
        local low = event.code == "insufficientSavings"
        return nil, event.error or (low and preset ~= 0 and t(Compression.presets[preset].insufficient)) or t("Couldn’t load the original file from your library."), low
    end
    if not event.path or type(event.bytes) ~= "number" or event.bytes <= 0 then
        return nil, t(item.video and "Couldn’t create an HEVC copy of the video." or "Couldn’t create an HEIC copy of the photo.")
    end
    if preset ~= 0 and item.bytes then
        if item.video and event.bytes > item.bytes * 0.9 then
            return nil, t(Compression.presets[preset].insufficient), true
        end
        if event.bytes >= item.bytes then
            return nil, t("The copy is %1$@. Keep the original to save space.", text.size(event.bytes)), false, true
        end
    end
    return { id = item.id, item = item, path = event.path, bytes = event.bytes }
end

function Compression.progress(text, item, preset, index, count)
    local t = text.t
    local media = t(item.video and "Videos" or "Photos")
    local mode = Compression.presets[preset]
    mode = mode and t(item.video and mode.videoProgress or mode.photoProgress) or t("Still Photos")
    return {
        title = count > 1 and t("%3$@ · %1$@ of %2$@", index, count, media) or media,
        value = t("Preparing"),
        detail = item.bytes and text.size(item.bytes) .. "  →  " .. mode or mode,
        symbol = item.video and "video.fill" or "photo.fill",
        batch = count > 1 and t("Processed %1$@ of %2$@", index - 1, count) or nil,
        total = (index - 1) / count,
        media = media, index = index, count = count, still = preset == 0,
    }
end

function Compression.updateProgress(text, card, event)
    local t = text.t
    if event.stage == "loading" then
        if card.encoding then return false end
        card.title = card.count > 1 and t("%3$@ · %1$@ of %2$@", card.index, card.count, "iCloud")
            or t("Downloading from iCloud")
    elseif not card.encoding then
        card.encoding, card.fraction = true, nil
        local name = card.still and t("Still Photos") or card.media
        if card.count > 1 then
            card.title = t("%3$@ · %1$@ of %2$@", card.index, card.count, name)
        else
            card.title = card.still and name or t("Compressing %1$@", name:lower())
        end
        card.value = card.still and t("Preparing") or t("Compressing…")
        card.symbol = card.still and "livephoto.slash" or "arrow.down.right.and.arrow.up.left"
    end
    local progress = event.progress
    if type(progress) == "number" and progress < math.huge and progress >= (card.fraction or 0) then
        card.fraction = math.min(progress, 1)
        card.value = math.floor(card.fraction * 100) .. "%"
    end
    return true
end

return Compression
