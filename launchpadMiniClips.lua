-----------------------------------------------------------------------------------------------
-- launchpadMiniClips.lua
--
-- Novation Launchpad Mini MK3 als Clip-Launcher mit Transport fuer Akai MPC.
-- Geschrieben gegen das MPC SDK 1.0 (Scripting-Interface 1.0, MPC 3.11):
-- docs/reference/mpc-sdk/midi-controller-scripts/docs/api-reference.md
--
-- Performance (MPC One): LEDs aendern sich nur, wenn die MPC eine Aenderung meldet, und dann nur
-- der betroffene Teil. Pulsieren und Blinken macht das Launchpad selbst (Palettenfarben), der
-- Timer laeuft nur, solange etwas ansteht. Einrichtung 1 s nach dem Laden.
--
-- Launchpad im Programmer-Modus (LED-Index = Note-/CC-Nummer):
--
--   [91 ^] [92 v] [93 <] [94 >] [95 Session] [96 Drums] [97 Keys] [98 User = USER/ARR]   (Logo: keine Taste)
--   +-----------------------------------------------+
--   | 8x7 Clip-Fenster, Noten 21-88                 |  [89] Szene 1
--   | Spalte = Spur, Zeile = Clip-Slot              |  [79] Szene 2
--   | Pad antippen = Clip auswaehlen und starten    |   ...
--   |                (Name auf dem Display)         |  [29] Szene 7
--   | Pad halten   = Clip auswaehlen + Grid View    |
--   |                (leerer Slot: neuen Clip anlegen)|
--   | SHIFT + Pad  = Clip in naechste freie Zeile  |
--   |                kopieren (gleiche Spur)        |
--   | ARR + Pad    = Dialog "Clip ins Arrangement" |
--   |-----------------------------------------------|
--   | Track Mute, Noten 11-18                       |  [19] SHIFT
--   |   Spurfarbe = Spur an, orange = stumm         |
--   |   Pad antippen = Mute umschalten (Loslassen)  |
--   |   Pad halten   = Clips der Spur stoppen       |
--   |   SHIFT + Pad = Spur auswaehlen (Fokus)       |
--   +-----------------------------------------------+
--
--   Szenentasten   Szene starten; mit SHIFT: spielende Clips als neue Szene an dieser Stelle einfuegen
--   Pfeile         Fenster um 1 verschieben; mit SHIFT um eine Bank
--   Session (95)   Play/Stop umschalten; mit SHIFT: Play from Start
--   Drums (96)     Stop; im Stillstand: zurueck zum Anfang
--                  mit SHIFT: Pad-Mute-Modus an/aus. Dann Clips nur in Reihe 1-5, Reihe 6-7 =
--                  Pad Mutes der fokussierten Drum-Spur (Reihe 6: Pad 1-8, Reihe 7: Pad 9-16),
--                  die MPC wechselt dafuer in ihren Modus "Pad Mute"
--   Keys (97)      Aufnahme an/aus
--   SHIFT (19)     antippen: alle Clips stoppen; gehalten: Shift (Taste "Stop Solo Mute")
--   USER/ARR (98)  antippen: Clip-Ansicht; ist sie schon offen: Main-Ansicht
--                  gehalten + Clip-Pad: Clip ins Arrangement kopieren (MPC-Dialog);
--                  mit SHIFT: zwischen Arrange-Ansicht und Clip-Matrix wechseln
-----------------------------------------------------------------------------------------------

----------------------------------------- CONSTANTS -------------------------------------------

local deviceName = "launchpadMiniClips"; -- muss dem Dateinamen entsprechen; auch Listener-ID
local scriptRevision = "clips-14";        -- bei jeder Aenderung hochzaehlen (erscheint beim Laden)
local displayTitle = "LP Mini MK3 Script";  -- erste Zeile aller Display-Meldungen
local midiPortIndex = 0;                 -- erste (einzige) output=-Zeile der .ini
local controlChannel = 0;                -- MIDI-Kanal 1

local gridSize = 8;
local normalClipRows = 7;                -- obere 7 Zeilen: Clips
local drumClipRows = 5;                  -- im Pad-Mute-Modus: obere 5 Zeilen Clips
local clipRows = normalClipRows;
local padUpperRow, padLowerRow = 5, 6;   -- Pad-Mute-Modus: Reihe 6 = Pad 1-8, Reihe 7 = Pad 9-16
local muteRow = 7;                       -- unterste Zeile (Noten 11-18): Track Mute
local firstGridNote = 11;                -- unten links; Note = 10 * (Zeile von unten + 1) + Spalte + 1
local lastGridNote = 88;

local ccUp, ccDown, ccLeft, ccRight = 91, 92, 93, 94;
local ccPlay, ccStop, ccRecord = 95, 96, 97;
local ccShift = 19;                      -- unten rechts ("Stop Solo Mute"), rechts neben der Mute-Zeile
local sceneCCs = { 89, 79, 69, 59, 49, 39, 29 };  -- rechte Spalte, oben nach unten (Szene 1-7)
local ccArrange = 98;                    -- User-Taste oben rechts: Arrangement-Taste (ARR)
local topCCs = { 91, 92, 93, 94, 95, 96, 97, 98 };

-- Namen aus "Mode and popup names" der API-Referenz (Schreibweise wie in MPC)
local modeArrange = "Arrange";
local modeClipMatrix = "Clip Matrix";
local modeMain = "Main Mode";
local modeGridView = "Grid View";        -- Clip-Editor fuer den gewaehlten Clip
local modePadMute = "Pad Mute";          -- MPC-Modus: Pads schalten Pad Mutes
local trackTypeDrum = "Drum";
local popupCopyClipToArrangement = "Copy Clip To Arrangment";

-- Launchpad-Mini-MK3-Sysex (Programmer's Reference Manual), ohne F0/F7
local sysexHeader = string.char(0x00, 0x20, 0x29, 0x02, 0x0D);
local cmdLed = 0x03;                     -- LED-Specs: <Typ> <Index> <Daten>; Typ 3 = RGB 0-127
local cmdLayout = 0x00;
local cmdFeedback = 0x0A;
local cmdMode = 0x0E;                    -- 0 = Live, 1 = Programmer
local maxSpecsPerMessage = 81;

-- Der Timer laeuft nur, solange etwas ansteht (Aenderung zeichnen, Pad gehalten, Start).
local timerIntervalMs = 50;
local holdTicks = 8;                     -- ab 400 ms gilt ein Pad als gehalten
local settleMs = 1000;                   -- nach dem Laden warten, bis Ports und Projekt bereit sind

-- Clip-Zustaende (api-reference.md, "Clip state values")
local stateEmpty = 1;
local stateReady = 2;
local stateWillPlay = 3;
local statePlaying = 4;
local stateWillStopPlaying = 5;
local stateWillRecord = 6;
local stateRecording = 7;
local stateOverdubbing = 10;

-- Farben (RGB 0-127)
local colourOff = { 0, 0, 0 };
local colourDim = { 10, 10, 10 };
local colourWhite = { 100, 100, 100 };
local colourGreen = { 0, 127, 0 };
local colourDimGreen = { 0, 18, 0 };
local colourRed = { 127, 0, 0 };
local colourDimRed = { 22, 0, 0 };
local colourOrange = { 127, 50, 0 };
local colourDimOrange = { 25, 10, 0 };
local colourCyan = { 0, 90, 127 };
local colourDimCyan = { 0, 14, 20 };
local colourPurple = { 70, 0, 127 };

-- Launchpad-Farbpalette 1-63 (0 = aus) als RGB 0-127, fuer Pulsieren/Blinken durch das Launchpad
-- selbst (das geht nur mit Palettenfarben). Werte aus dem Farbdiagramm des Programmer's Reference
-- Manual (Ardour, libs/surfaces/launchpad_x/lpx.cc), auf volle Saettigung umgerechnet.
local palette = {
    { 66, 66, 66 }, { 100, 100, 100 }, { 127, 127, 127 }, { 127, 66, 66 },  -- 1-4
    { 127, 0, 0 }, { 100, 0, 0 }, { 66, 0, 0 }, { 127, 117, 93 },  -- 5-8
    { 127, 66, 0 }, { 100, 35, 0 }, { 66, 17, 0 }, { 127, 113, 51 },  -- 9-12
    { 127, 127, 0 }, { 100, 100, 0 }, { 66, 66, 0 }, { 100, 127, 51 },  -- 13-16
    { 78, 127, 0 }, { 51, 100, 0 }, { 26, 66, 0 }, { 78, 127, 66 },  -- 17-20
    { 0, 127, 0 }, { 0, 100, 0 }, { 0, 66, 0 }, { 78, 127, 78 },  -- 21-24
    { 0, 127, 35 }, { 0, 100, 17 }, { 0, 66, 8 }, { 78, 127, 86 },  -- 25-28
    { 0, 127, 86 }, { 0, 100, 51 }, { 0, 66, 26 }, { 78, 127, 117 },  -- 29-32
    { 0, 127, 109 }, { 0, 100, 78 }, { 0, 66, 43 }, { 78, 117, 127 },  -- 33-36
    { 0, 113, 127 }, { 0, 82, 100 }, { 0, 51, 66 }, { 78, 100, 127 },  -- 37-40
    { 0, 82, 127 }, { 0, 51, 100 }, { 0, 26, 66 }, { 51, 35, 127 },  -- 41-44
    { 0, 0, 127 }, { 0, 0, 100 }, { 0, 0, 66 }, { 86, 66, 127 },  -- 45-48
    { 51, 0, 127 }, { 26, 0, 100 }, { 17, 0, 66 }, { 127, 66, 127 },  -- 49-52
    { 127, 0, 127 }, { 100, 0, 100 }, { 66, 0, 66 }, { 127, 66, 93 },  -- 53-56
    { 127, 0, 78 }, { 100, 0, 51 }, { 66, 0, 35 }, { 127, 17, 0 },  -- 57-60
    { 109, 66, 0 }, { 100, 78, 0 }, { 51, 51, 0 },  -- 61-63
};

------------------------------------- SHARED VARIABLES ----------------------------------------

local aperture = nil;
local ledCache = {};          -- LED-Index -> "r,g,b" zuletzt gesendet
local pendingSpecs = {};
local ticks = 0;
local dirty = true;           -- alles neu zeichnen
local pendingParts = {};      -- Schluessel -> Zeichenfunktion: nur diese Teile neu zeichnen
local timerRunning = false;
local ready = false;          -- Einrichtung nach settleMs erledigt
local paletteCache = {};      -- "r,g,b" -> naechste Palettenfarbe
local shiftHeld = false;
local arrangeHeld = false;   -- ARR-Taste (98) gehalten
local arrangeUsed = false;   -- ARR wurde als Modifier benutzt: beim Loslassen kein Ansichtswechsel
local shiftUsed = false;      -- SHIFT (19) wurde als Shift benutzt: beim Loslassen kein "alle stoppen"
local gridListened = {};      -- Properties, auf die das Fenster gerade hoert
local trackListened = {};     -- Mute/Colour der sichtbaren Spuren
local needsRebind = false;    -- Fenster oder Spuranzahl geaendert: Listener im Timer neu binden
local heldPads = {};          -- Note -> { column, row, since, selected } fuer Clip- und Mute-Pads
local drumMode = false;       -- Pad-Mute-Modus (SHIFT + DRUMS)
local heldDrumPads = {};      -- Note -> MPC-Pad (1-16), solange gedrueckt
local padListened = {};       -- Listener des Pad-Mute-Modus
local drumFocusChanged = false;
local transportListened = {};

----------------------------------------- FUNCTIONS -------------------------------------------

local function resetState()
    aperture = launchpadMiniClips.clipMatrixAperture;
    ledCache = {};
    pendingSpecs = {};
    ticks = 0;
    dirty = true;
    pendingParts = {};
    timerRunning = false;
    ready = false;
    shiftHeld = false;
    shiftUsed = false;
    arrangeHeld = false;
    arrangeUsed = false;
    gridListened = {};
    trackListened = {};
    transportListened = {};
    needsRebind = false;
    heldPads = {};
    drumMode = false;
    clipRows = normalClipRows;
    heldDrumPads = {};
    padListened = {};
    drumFocusChanged = false;
end

-- Geraet ---------------------------------------------------------------------------------------

local function sendDeviceCommand(command, ...)
    local bytes = { ... };
    local data = sysexHeader .. string.char(command);
    for _, b in ipairs(bytes) do
        data = data .. string.char(b);
    end
    launchpadMiniClips.midiOut.SendMIDISysex(data, midiPortIndex);
end

local function clamp7(v)
    v = math.floor(v);
    if v < 0 then return 0; end
    if v > 127 then return 127; end
    return v;
end

-- colour: { r, g, b } (fest), oder { pulse = Palette } / { flash = { A, B } } (macht das Launchpad)
local function setLed(index, colour)
    local spec;
    if colour.pulse ~= nil then
        spec = string.char(2, index, colour.pulse);
    elseif colour.flash ~= nil then
        spec = string.char(1, index, colour.flash[2], colour.flash[1]);
    else
        spec = string.char(3, index, clamp7(colour[1]), clamp7(colour[2]), clamp7(colour[3]));
    end
    local before = ledCache[index];
    if before == spec then
        return;
    end
    ledCache[index] = spec;
    if before ~= nil and before:byte(1) ~= 3 and spec:byte(1) == 3 then
        -- Pulsieren/Blinken sicher beenden, bevor die feste Farbe kommt
        pendingSpecs[#pendingSpecs + 1] = string.char(0, index, 0);
    end
    pendingSpecs[#pendingSpecs + 1] = spec;
end

-- Timer nur bei Bedarf: Start setzt das Intervall zurueck, darum nur, wenn er nicht laeuft
local function wake()
    if not timerRunning then
        timerRunning = true;
        launchpadMiniClips.timer.Start(timerIntervalMs);
    end
end

local function requestRepaint()
    dirty = true;
    wake();
end

-- Gesammelte LED-Specs senden: Kopf + bis zu 81 Specs je Sysex-Nachricht
local function flushLeds()
    local first = 1;
    while first <= #pendingSpecs do
        local last = math.min(first + maxSpecsPerMessage - 1, #pendingSpecs);
        local data = sysexHeader .. string.char(cmdLed) .. table.concat(pendingSpecs, "", first, last);
        launchpadMiniClips.midiOut.SendMIDISysex(data, midiPortIndex);
        first = last + 1;
    end
    pendingSpecs = {};
end

-- Positionen -----------------------------------------------------------------------------------

-- Pad-Note -> Fensterposition (Spalte 0 = links, Zeile 0 = oben); nil fuer Nicht-Grid-Noten
local function noteToCell(note)
    if note < firstGridNote or note > lastGridNote then
        return nil;
    end
    local column = note % 10 - 1;
    local rowFromBottom = note // 10 - 1;
    if column < 0 or column >= gridSize then
        return nil;
    end
    return column, gridSize - 1 - rowFromBottom;
end

local function cellToLed(column, row)
    return 10 * (gridSize - row) + column + 1;
end

-- Farben ---------------------------------------------------------------------------------------

-- MPC-Farbe (ARGB, 8 Bit je Kanal) -> Launchpad-RGB (7 Bit), mit Helligkeitsfaktor
local function mpcColourToRgb(argb, scale)
    local c = math.tointeger(argb) or 0;
    local r, g, b = (c >> 16) & 0xFF, (c >> 8) & 0xFF, c & 0xFF;
    if r + g + b == 0 then
        r, g, b = 128, 128, 128;
    end
    return { r / 2 * scale, g / 2 * scale, b / 2 * scale };
end

-- Naechste Palettenfarbe (0 = aus) zu einer RGB-Farbe, zwischengespeichert
local function nearestPalette(rgb)
    local r, g, b = clamp7(rgb[1]), clamp7(rgb[2]), clamp7(rgb[3]);
    local key = r .. "," .. g .. "," .. b;
    local cached = paletteCache[key];
    if cached ~= nil then
        return cached;
    end
    local best, bestDistance = 0, r * r + g * g + b * b;
    for index, c in ipairs(palette) do
        local dr, dg, db = r - c[1], g - c[2], b - c[3];
        local distance = 2 * dr * dr + 4 * dg * dg + db * db;  -- Gruen zaehlt fuers Auge am meisten
        if distance < bestDistance then
            best, bestDistance = index, distance;
        end
    end
    paletteCache[key] = best;
    return best;
end

-- Blinken zwischen zwei Farben und Pulsieren macht das Launchpad selbst (kein Neuzeichnen)
local function blink(onColour, offColour)
    return { flash = { nearestPalette(onColour), nearestPalette(offColour) } };
end

local function pulse(rgb)
    return { pulse = nearestPalette(rgb) };
end

-- Zeichnen -------------------------------------------------------------------------------------

local function clipColour(clip)
    if clip.IsArrangement.value then
        return colourOff;
    end
    local state = clip.State.value;
    if state == statePlaying then
        return pulse(mpcColourToRgb(clip.Colour.value, 1));
    elseif state == stateWillPlay or state == stateWillStopPlaying then
        return blink(colourGreen, colourDimGreen);
    elseif state == stateRecording or state == stateOverdubbing then
        return colourRed;
    elseif state >= stateWillRecord then
        return blink(colourRed, colourDimRed);
    elseif state == stateReady then
        return mpcColourToRgb(clip.Colour.value, clip.Selected.value and 1 or 0.6);
    elseif clip.Selected.value then
        return colourDim;
    end
    return colourOff;
end

-- Spur unter einer Fensterspalte (nil, wenn dort keine Spur ist)
local function trackAt(column)
    local index = aperture.OriginX.value + column;
    if index >= mpc.tracks.normalTracks.Count.value then
        return nil;
    end
    return mpc.tracks.normalTracks[index];
end

local function muteColour(track)
    if track == nil then
        return colourOff;
    end
    if track.Mute.value then
        return colourOrange;
    end
    return mpcColourToRgb(track.Colour.value, 1);
end

-- Szenentasten in der Szenenfarbe: halbhell = bereit, pulsierend = spielt
local function sceneColour(scene)
    local state = scene.State.value;
    if state <= stateEmpty then
        return colourOff;
    elseif state == statePlaying then
        return pulse(mpcColourToRgb(scene.Colour.value, 1));
    elseif state == stateRecording or state == stateOverdubbing then
        return colourRed;
    elseif state == stateWillPlay or state == stateWillStopPlaying then
        return blink(colourGreen, colourDimGreen);
    elseif state >= stateWillRecord then
        return blink(colourRed, colourDimRed);
    end
    return mpcColourToRgb(scene.Colour.value, 0.5);
end

local function paintTop()
    local arrowColour = shiftHeld and colourOrange or colourWhite;
    setLed(ccUp, aperture.CanMoveUp.value and arrowColour or colourDim);
    setLed(ccDown, aperture.CanMoveDown.value and arrowColour or colourDim);
    setLed(ccLeft, aperture.CanMoveLeft.value and arrowColour or colourDim);
    setLed(ccRight, aperture.CanMoveRight.value and arrowColour or colourDim);

    local playing = mpc.sequencer.Playing.value;
    local recordState = mpc.sequencer.RecordState.value;  -- 0 aus, 1 vorbereitet, 2 Aufnahme
    setLed(ccPlay, playing and colourGreen or colourDimGreen);
    if drumMode then
        setLed(ccStop, colourPurple);
    else
        setLed(ccStop, playing and colourWhite or colourDim);
    end
    if recordState == 2 then
        setLed(ccRecord, colourRed);
    elseif recordState == 1 then
        setLed(ccRecord, blink(colourRed, colourDimRed));
    else
        setLed(ccRecord, colourDimRed);
    end
    setLed(ccShift, shiftHeld and colourOrange or colourDimOrange);
    local mode = mpc.engineMode.CurrentMode.value;
    local viewOpen = mode == modeArrange or mode == modeClipMatrix;
    setLed(ccArrange, (arrangeHeld or viewOpen) and colourCyan or colourDimCyan);
end

-- Pad-Mute-Modus ------------------------------------------------------------------------------

local function isDrumFocus()
    return mpc.tracks.currentTrack.Type.value == trackTypeDrum;
end

-- MPC-Pad 1-16 (aktuelle Bank) fuer eine Launchpad-Position im Pad-Mute-Modus, sonst nil
local function drumPadAt(column, row)
    if not drumMode then
        return nil;
    end
    if row == padUpperRow then
        return 1 + column;
    elseif row == padLowerRow then
        return 9 + column;
    end
    return nil;
end

-- Das Launchpad zeigt die Farbe, die die MPC auf dem Pad zeigt (im Modus "Pad Mute": stumm/an)
local function drumPadColour(pad)
    if not isDrumFocus() then
        return colourOff;
    end
    local argb = mpc.controlSurface.pads[pad - 1].Colour.value;
    if (math.tointeger(argb) or 0) & 0xFFFFFF == 0 then
        return colourOff;
    end
    return mpcColourToRgb(argb, 1);
end

-- Einzelne Teile zeichnen (fuer Listener: nur das, was sich geaendert hat)
local function paintClip(column, row)
    if row < clipRows then
        setLed(cellToLed(column, row), clipColour(aperture.clipProperties[column][row]));
    end
end

local function paintScene(row)
    if row < clipRows then
        setLed(sceneCCs[row + 1], sceneColour(aperture.sceneProperties[row]));
    else
        setLed(sceneCCs[row + 1], colourOff);
    end
end

local function paintMute(column)
    setLed(cellToLed(column, muteRow), muteColour(trackAt(column)));
end

-- MPC-Pad 1-16 im Pad-Mute-Modus
local function paintDrumPad(pad)
    if not drumMode then
        return;
    end
    local index = pad - 1;
    local row = index < 8 and padUpperRow or padLowerRow;
    setLed(cellToLed(index % 8, row), drumPadColour(pad));
end

local function paintAll()
    for column = 0, gridSize - 1 do
        for row = 0, clipRows - 1 do
            paintClip(column, row);
        end
        paintMute(column);
    end
    for pad = 1, 16 do
        paintDrumPad(pad);
    end
    for row = 0, #sceneCCs - 1 do
        paintScene(row);
    end
    paintTop();
end

local function turnLightsOff()
    ledCache = {};
    for row = 0, gridSize - 1 do
        for column = 0, gridSize - 1 do
            setLed(cellToLed(column, row), colourOff);
        end
    end
    for _, cc in ipairs(sceneCCs) do
        setLed(cc, colourOff);
    end
    setLed(ccShift, colourOff);
    for _, cc in ipairs(topCCs) do
        setLed(cc, colourOff);
    end
    flushLeds();
end

-- Listener -------------------------------------------------------------------------------------
-- Listener merken sich nur, welcher Teil neu zu zeichnen ist, und wecken den Timer; gezeichnet
-- wird dort, gesammelt. So bleibt jeder Callback kurz, und nur Geaendertes wird gelesen.

local function listenTo(property, list, key, painter)
    if key == nil then
        property:listen(requestRepaint, deviceName);
    else
        property:listen(function()
            pendingParts[key] = painter;
            wake();
        end, deviceName);
    end
    list[#list + 1] = property;
end

local function stopListeningAll(list)
    for _, property in ipairs(list) do
        property:stopListening(deviceName);
    end
end

local function markRebind()
    needsRebind = true;
    wake();
end

-- Mute und Farbe der Spuren unter den 8 Spalten
local function refreshTrackBindings()
    stopListeningAll(trackListened);
    trackListened = {};
    for column = 0, gridSize - 1 do
        local track = trackAt(column);
        if track ~= nil then
            local painter = function() paintMute(column); end;
            listenTo(track.Mute, trackListened, "mute" .. column, painter);
            listenTo(track.Colour, trackListened, "mute" .. column, painter);
        end
    end
    requestRepaint();
end

local function refreshGridBindings()
    stopListeningAll(gridListened);
    gridListened = {};
    for column = 0, gridSize - 1 do
        for row = 0, clipRows - 1 do
            local clip = aperture.clipProperties[column][row];
            local key = "clip" .. column .. "," .. row;
            local painter = function() paintClip(column, row); end;
            listenTo(clip.State, gridListened, key, painter);
            listenTo(clip.Colour, gridListened, key, painter);
            listenTo(clip.Selected, gridListened, key, painter);
        end
    end
    for row = 0, clipRows - 1 do
        local painter = function() paintScene(row); end;
        listenTo(aperture.sceneProperties[row].State, gridListened, "scene" .. row, painter);
        listenTo(aperture.sceneProperties[row].Colour, gridListened, "scene" .. row, painter);
    end
    listenTo(aperture.CanMoveUp, gridListened, "top", paintTop);
    listenTo(aperture.CanMoveDown, gridListened, "top", paintTop);
    listenTo(aperture.CanMoveLeft, gridListened, "top", paintTop);
    listenTo(aperture.CanMoveRight, gridListened, "top", paintTop);
    -- Spalten zeigen andere Spuren oder Spuren kommen/gehen: Spur-Listener neu binden
    aperture.OriginX:listen(markRebind, deviceName);
    gridListened[#gridListened + 1] = aperture.OriginX;
    mpc.tracks.normalTracks.Count:listen(markRebind, deviceName);
    gridListened[#gridListened + 1] = mpc.tracks.normalTracks.Count;
    refreshTrackBindings();
    requestRepaint();  -- Listener feuern nicht beim Registrieren: Zustand neu lesen
end

local function refreshTransportBindings()
    stopListeningAll(transportListened);
    transportListened = {};
    listenTo(mpc.sequencer.Playing, transportListened, "top", paintTop);
    listenTo(mpc.sequencer.RecordState, transportListened, "top", paintTop);
    listenTo(mpc.engineMode.CurrentMode, transportListened, "top", paintTop);  -- LED der ARR-Taste
    requestRepaint();
end

local function onDrumFocusChanged()
    drumFocusChanged = true;
    requestRepaint();
end

-- Pad-Mute-Modus: Pad-Farben und Spurtyp der fokussierten Spur beobachten (keine Abfrage im Timer)
local function refreshDrumBindings()
    stopListeningAll(padListened);
    padListened = {};
    if not drumMode then
        return;
    end
    for index = 0, 15 do
        listenTo(mpc.controlSurface.pads[index].Colour, padListened, "pad" .. index,
            function() paintDrumPad(index + 1); end);
    end
    mpc.tracks.currentTrack.Type:listen(onDrumFocusChanged, deviceName);
    padListened[#padListened + 1] = mpc.tracks.currentTrack.Type;
    requestRepaint();
end

local function releaseDrumPads()
    for _, pad in pairs(heldDrumPads) do
        pcall(mpc.controlSurface.pads.Release, pad);
    end
    heldDrumPads = {};
end

-- Fokus auf eine Drum-Spur: die MPC in ihren Modus "Pad Mute" bringen, damit Pads Mutes schalten
local function enterPadMuteScreen()
    if isDrumFocus() and mpc.engineMode.CurrentMode.value ~= modePadMute then
        mpc.engineMode.RequestModeChange(modePadMute);
    end
end

-- Aktionen -------------------------------------------------------------------------------------

local function skipArrangementRow()
    -- Liegt die Arrangement-Zeile oben im Fenster, beginnt das Fenster eine Zeile tiefer.
    if aperture.sceneProperties[0].IsArrangement.value then
        aperture.SetMinY(aperture.OriginY.value + 1);
        aperture.MoveToRow(aperture.OriginY.value + 1);
    end
end

-- Clip- und Spurname auf dem MPC-Display (nur fuer vorhandene Clips)
local function showClipInfo(column, row)
    local clip = aperture.clipProperties[column][row];
    if clip.State.value < stateReady then
        return;
    end
    local name = clip.Name.value;
    if name == nil or name == "" then
        name = "(no name)";
    end
    mpc.ui.ShowTUIFeedback(name, aperture.trackProperties[column].Name.value);
end

local function launchClip(column, row)
    if aperture.clipProperties[column][row].IsArrangement.value then
        return;
    end
    aperture.SelectClip(column, row);
    aperture.TriggerClip(column, row);
    showClipInfo(column, row);
end

-- Pad gehalten: Clip auswaehlen (nicht starten) und im Grid View oeffnen.
-- Leerer Slot: dort zuerst einen neuen Clip anlegen.
local function selectClipOnly(column, row)
    local clip = aperture.clipProperties[column][row];
    if clip.IsArrangement.value or clip.State.value < stateEmpty then
        return;
    end
    if clip.State.value == stateEmpty then
        mpc.clipMatrix.CreateClip(aperture.ToGlobalColumn(column), aperture.ToGlobalRow(row));
        mpc.ui.ShowTUIFeedback(displayTitle, "New clip");
    end
    aperture.SelectClip(column, row);
    showClipInfo(column, row);
    mpc.engineMode.RequestModeChange(modeGridView);
end

-- Mute-Pad gehalten: Clips dieser Spur stoppen
local function stopTrack(column)
    if trackAt(column) == nil then
        return;
    end
    aperture.StopClipsOnTrack(column);
    mpc.ui.ShowTUIFeedback(aperture.trackProperties[column].Name.value, "Track stopped");
end

-- ARR + Clip-Pad: Clip auswaehlen und den MPC-Dialog "Clip ins Arrangement kopieren" oeffnen
local function copyClipToArrangement(column, row)
    local clip = aperture.clipProperties[column][row];
    if clip.IsArrangement.value or clip.State.value < stateReady then
        return;
    end
    aperture.SelectClip(column, row);
    showClipInfo(column, row);
    mpc.engineMode.RequestModeChange(popupCopyClipToArrangement);
end

-- SHIFT + ARR: zwischen Arrange-Ansicht und Clip-Matrix wechseln
local function toggleArrangeView()
    if mpc.engineMode.CurrentMode.value == modeArrange then
        mpc.engineMode.RequestModeChange(modeClipMatrix);
    else
        mpc.engineMode.RequestModeChange(modeArrange);
    end
end

-- USER antippen: Clip-Ansicht; ist sie schon offen, zur Main-Ansicht
local function toggleClipView()
    if mpc.engineMode.CurrentMode.value == modeClipMatrix then
        mpc.engineMode.RequestModeChange(modeMain);
    else
        mpc.engineMode.RequestModeChange(modeClipMatrix);
    end
end

local function arrangeChanged(pressed)
    if pressed then
        if shiftHeld then
            shiftUsed = true;
            toggleArrangeView();
            return;
        end
        arrangeHeld = true;
        arrangeUsed = false;
    elseif arrangeHeld then
        arrangeHeld = false;
        if not arrangeUsed then
            toggleClipView();
        end
    end
    requestRepaint();
end

local function toggleMute(column)
    local track = trackAt(column);
    if track ~= nil then
        track.Mute.value = not track.Mute.value;
    end
end

-- SHIFT + Clip-Pad: vorhandenen Clip in den naechsten freien Slot darunter (gleiche Spur)
-- kopieren. Leere Slots und Arrangement-Slots: nichts tun.
local function duplicateClipDown(column, row)
    local clip = aperture.clipProperties[column][row];
    if clip.IsArrangement.value or clip.State.value < stateReady then
        return;
    end
    local globalColumn = aperture.ToGlobalColumn(column);
    local globalRow = aperture.ToGlobalRow(row);
    local matrix = mpc.clipMatrix;
    for target = globalRow + 1, matrix.GetRows() - 1 do
        if not matrix.HasClip(globalColumn, target) then
            matrix.CopyClip(globalColumn, globalRow, globalColumn, target);
            mpc.ui.ShowTUIFeedback(displayTitle, "Clip copied");
            return;
        end
    end
    mpc.ui.ShowTUIFeedback(displayTitle, "No free slot below");
end

local function focusTrack(column)
    if trackAt(column) ~= nil then
        aperture.SelectTrack(column);
    end
end

local function moveWindow(direction)
    if shiftHeld then
        shiftUsed = true;
        if direction == "up" then aperture.BankUp(1);
        elseif direction == "down" then aperture.BankDown(1);
        elseif direction == "left" then aperture.BankLeft(1);
        else aperture.BankRight(1); end
    else
        if direction == "up" then aperture.MoveUp(1);
        elseif direction == "down" then aperture.MoveDown(1);
        elseif direction == "left" then aperture.MoveLeft(1);
        else aperture.MoveRight(1); end
    end
    refreshGridBindings();
end

local function playPressed()
    if shiftHeld then
        shiftUsed = true;
        mpc.sequencer.PlayStart();
    else
        mpc.sequencer.TogglePlay();
    end
end

local function toggleDrumMode()
    drumMode = not drumMode;
    clipRows = drumMode and drumClipRows or normalClipRows;
    heldPads = {};
    releaseDrumPads();
    aperture.SetRows(clipRows);
    refreshGridBindings();
    refreshDrumBindings();
    if drumMode then
        enterPadMuteScreen();
        mpc.ui.ShowTUIFeedback(displayTitle, isDrumFocus() and "Pad mutes" or "Pad mutes (select a drum track)");
    else
        if mpc.engineMode.CurrentMode.value == modePadMute then
            mpc.engineMode.RequestModeChange(modeClipMatrix);
        end
        mpc.ui.ShowTUIFeedback(displayTitle, "Clip matrix 8x7");
    end
    requestRepaint();
end

local function stopPressed()
    if shiftHeld then
        shiftUsed = true;
        toggleDrumMode();
        return;
    end
    if mpc.sequencer.Playing.value then
        mpc.sequencer.Stop();
    else
        mpc.sequencer.JumpToBeginning();
    end
end

local function recordPressed()
    if mpc.sequencer.RecordState.value ~= 0 then
        mpc.sequencer.RecordOff();
    else
        mpc.sequencer.Record();
    end
end

local function shiftChanged(pressed)
    if pressed then
        shiftHeld = true;
        shiftUsed = false;
    else
        if shiftHeld and not shiftUsed then
            mpc.clipMatrix.StopAllClips();
        end
        shiftHeld = false;
    end
    requestRepaint();
end

-- SHIFT + Szene: spielende Clips als neue Szene an der Stelle der gedrueckten Szene einfuegen
-- (die gedrueckte Szene rutscht eine Zeile nach unten)
local function captureScene(row)
    mpc.clipMatrix.InsertRowAndCapture(aperture.ToGlobalRow(row));
    mpc.ui.ShowTUIFeedback(displayTitle, "Scene captured");
end

local function scenePressed(row)
    if row >= clipRows then
        return;                        -- neben den Pad-Mute-Reihen: ohne Funktion
    end
    if shiftHeld then
        shiftUsed = true;
        captureScene(row);
    else
        aperture.TriggerRow(row);
    end
end

local ccActions = {
    [ccUp] = function() moveWindow("up"); end,
    [ccDown] = function() moveWindow("down"); end,
    [ccLeft] = function() moveWindow("left"); end,
    [ccRight] = function() moveWindow("right"); end,
    [ccPlay] = playPressed,
    [ccStop] = stopPressed,
    [ccRecord] = recordPressed,
};
for i, cc in ipairs(sceneCCs) do
    ccActions[cc] = function() scenePressed(i - 1); end
end

local function forEachGridNote(fn)
    for rowFromBottom = 1, gridSize do
        for column = 1, gridSize do
            fn(10 * rowFromBottom + column);
        end
    end
end

local function forEachControlCC(fn)
    for _, cc in ipairs(sceneCCs) do fn(cc); end
    for _, cc in ipairs(topCCs) do fn(cc); end
    fn(ccShift);
end

--------------------------- REQUIRED FUNCTIONS -------------------------
---------------------------- Called from MPC ---------------------------

function launchpadMiniClips.HandleMIDINoteOn(channel, note, velocity)
    if channel ~= controlChannel or not ready then
        return;
    end
    local column, row = noteToCell(note);
    if column == nil then
        return;
    end
    if shiftHeld then
        shiftUsed = true;
    end
    if arrangeHeld then
        arrangeUsed = true;
    end
    local pad = drumPadAt(column, row);
    if pad ~= nil then
        if isDrumFocus() then
            heldDrumPads[note] = pad;
            mpc.controlSurface.pads.Press(pad, 1.0);   -- im Modus "Pad Mute": Mute umschalten
        end
        return;
    end
    if row == muteRow and shiftHeld then
        focusTrack(column);
    elseif row == muteRow then
        -- Mute erst beim Loslassen; wer haelt, stoppt die Spur (siehe HandleTimer)
        heldPads[note] = { column = column, row = row, since = ticks, selected = false, mute = true };
    elseif shiftHeld then
        duplicateClipDown(column, row);
    elseif arrangeHeld then
        copyClipToArrangement(column, row);
    else
        -- Start erst beim Loslassen; wer haelt, waehlt nur aus (siehe HandleTimer)
        heldPads[note] = { column = column, row = row, since = ticks, selected = false };
    end
    requestRepaint();
end

function launchpadMiniClips.HandleMIDINoteOff(channel, note, velocity)
    if channel == controlChannel and heldDrumPads[note] ~= nil then
        local pad = heldDrumPads[note];
        heldDrumPads[note] = nil;
        mpc.controlSurface.pads.Release(pad);
        return;
    end
    local held = heldPads[note];
    if channel ~= controlChannel or held == nil then
        return;
    end
    heldPads[note] = nil;
    if held.selected then
        -- Halten wurde schon im Timer ausgefuehrt
    elseif held.mute then
        toggleMute(held.column);
    else
        launchClip(held.column, held.row);
    end
    requestRepaint();
end

function launchpadMiniClips.HandleMIDICC(channel, cc, value)
    if channel ~= controlChannel or not ready then
        return;
    end
    if cc == ccShift then
        shiftChanged(value > 0);
        return;
    end
    if cc == ccArrange then
        arrangeChanged(value > 0);
        return;
    end
    if value == 0 then
        return;
    end
    local action = ccActions[cc];
    if action ~= nil then
        action();
        requestRepaint();
    end
end

function launchpadMiniClips.HandleMIDISysex(sysexChars)
end

-- Einrichtung, settleMs nach OnLoad: beim MPC-Start kann das Script laden, bevor alle Ports offen
-- sind und das Projekt fertig ist; die ersten Nachrichten nach dem Oeffnen eines USB-Ports koennen
-- verloren gehen (beim APC-mini-Script auf einer MPC One beobachtet).
local function setUp()
    ready = true;

    -- Launchpad in den Programmer-Modus, eigene Tastenbeleuchtung aus
    sendDeviceCommand(cmdMode, 1);
    sendDeviceCommand(cmdFeedback, 0, 1);

    -- Eigenes 8x7-Fenster auf die Clip-Matrix, immer auf den normalen Spuren
    -- (die Mute-Zeile adressiert mpc.tracks.normalTracks)
    aperture.SetFollowsTUI(false);
    aperture.SetFollowsTUIActiveMatrix(false);
    aperture.ActiveMatrix.value = "Normal";
    aperture.SetColumns(gridSize);
    aperture.SetRows(clipRows);
    aperture.SetLabel("LP MINI");
    skipArrangementRow();
    aperture.Show();

    refreshTransportBindings();
    refreshGridBindings();

    print(deviceName .. ": loaded revision " .. scriptRevision);
    mpc.ui.ShowTUIFeedback(displayTitle, scriptRevision);
end

local function busy()
    return dirty or needsRebind or drumFocusChanged or next(pendingParts) ~= nil or next(heldPads) ~= nil;
end

function launchpadMiniClips.HandleTimer()
    if not ready then
        setUp();
        timerRunning = true;
        launchpadMiniClips.timer.Start(timerIntervalMs);  -- ab jetzt der normale Takt
    end
    ticks = ticks + 1;
    for _, held in pairs(heldPads) do
        if not held.selected and ticks - held.since >= holdTicks then
            held.selected = true;
            if held.mute then
                stopTrack(held.column);
            else
                selectClipOnly(held.column, held.row);
            end
        end
    end
    if drumFocusChanged then
        drumFocusChanged = false;
        if drumMode then
            enterPadMuteScreen();
        end
    end
    if needsRebind then
        needsRebind = false;
        refreshTrackBindings();
    end
    if dirty then
        dirty = false;
        pendingParts = {};
        paintAll();
    else
        local parts = pendingParts;
        pendingParts = {};
        for _, painter in pairs(parts) do
            painter();
        end
    end
    flushLeds();
    if not busy() and next(heldPads) == nil then
        timerRunning = false;
        launchpadMiniClips.timer.Stop();   -- nichts zu tun: der naechste Listener weckt ihn wieder
    end
end

function launchpadMiniClips.OnLoad()
    resetState();
    forEachGridNote(function(note)
        launchpadMiniClips.mappings.script.AddNoteToScript(controlChannel, note);
    end);
    forEachControlCC(function(cc)
        launchpadMiniClips.mappings.script.AddCCToScript(controlChannel, cc);
    end);
    -- Der Rest folgt im ersten Timer-Aufruf (setUp)
    timerRunning = true;
    launchpadMiniClips.timer.Start(settleMs);
end

function launchpadMiniClips.OnUnload()
    -- Umkehrung von OnLoad
    launchpadMiniClips.timer.Stop();
    timerRunning = false;
    releaseDrumPads();
    stopListeningAll(padListened);
    padListened = {};
    stopListeningAll(trackListened);
    stopListeningAll(gridListened);
    stopListeningAll(transportListened);
    trackListened, gridListened, transportListened = {}, {}, {};

    forEachGridNote(function(note)
        launchpadMiniClips.mappings.script.RemoveNoteToScript(controlChannel, note);
    end);
    forEachControlCC(function(cc)
        launchpadMiniClips.mappings.script.RemoveCCToScript(controlChannel, cc);
    end);

    if not ready then
        return;                        -- noch nicht eingerichtet: Launchpad nie umgeschaltet
    end
    aperture.Hide();

    -- Licht aus, Launchpad zurueck in den Live-Modus (Custom-Layout 1)
    turnLightsOff();
    sendDeviceCommand(cmdFeedback, 1, 1);
    sendDeviceCommand(cmdMode, 0);
    sendDeviceCommand(cmdLayout, 0x04);
end
