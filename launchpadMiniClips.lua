-----------------------------------------------------------------------------------------------
-- launchpadMiniClips.lua
--
-- Novation Launchpad Mini MK3 als Clip-Launcher mit Transport fuer Akai MPC.
-- Geschrieben gegen das MPC SDK 1.0 (Scripting-Interface 1.0, MPC 3.11):
-- docs/reference/mpc-sdk/midi-controller-scripts/docs/api-reference.md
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
--   Drums (96)     Stop; im Stillstand: zurueck zum Anfang; mit SHIFT: Step-Modus an/aus
--
--   Step-Modus (SHIFT + STOP): obere 2 Reihen = Step 1-16 des MPC-Step-Sequencers (Lichter
--   gespiegelt, antippen = Step setzen/loeschen); < > = vorherige/naechste 16 Steps.
--   Step halten: Reihen 3-7 werden 8 Fader fuer Q-Link 1-8 (5 Stufen), ^ v = zuletzt benutzten
--   Q-Link fein verstellen; die MPC haelt dabei den Step gedrueckt (wie mit der Hand).
--   Mute-Zeile, Szenen und Transport wie sonst
--   Keys (97)      Aufnahme an/aus
--   SHIFT (19)     antippen: alle Clips stoppen; gehalten: Shift (Taste "Stop Solo Mute")
--   USER/ARR (98)  antippen: Clip-Ansicht; ist sie schon offen: Main-Ansicht
--                  gehalten + Clip-Pad: Clip ins Arrangement kopieren (MPC-Dialog);
--                  mit SHIFT: zwischen Arrange-Ansicht und Clip-Matrix wechseln
-----------------------------------------------------------------------------------------------

----------------------------------------- CONSTANTS -------------------------------------------

local deviceName = "launchpadMiniClips"; -- muss dem Dateinamen entsprechen; auch Listener-ID
local scriptRevision = "clips-13";        -- bei jeder Aenderung hochzaehlen (erscheint beim Laden)
local displayTitle = "LP Mini MK3 Script";  -- erste Zeile aller Display-Meldungen
local midiPortIndex = 0;                 -- erste (einzige) output=-Zeile der .ini
local controlChannel = 0;                -- MIDI-Kanal 1

local gridSize = 8;
local clipRows = 7;                      -- obere 7 Zeilen: Clips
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
local modeStepSequencer = "Step Sequencer";

-- Step-Modus: Step (1-16) -> MPC-Pad (1-16, 1 = unten links), wenn die MPC keine eigenen
-- Step-Tasten hat (MPC One) und die Steps auf ihren Pads zeigt. Annahme: Steps laufen wie Text,
-- Step 1 = Pad 13 (oben links). Auf dem Geraet pruefen.
local stepToPad = { 13, 14, 15, 16, 9, 10, 11, 12, 5, 6, 7, 8, 1, 2, 3, 4 };
local stepCount = 16;
local stepLitFrom = 0.5;                 -- dunklere Step-Lichter gelten als leerer Step
local faderColumns = 8;                  -- Q-Link 1-8
local faderPositions = { 0, 32, 64, 96, 127 };  -- Stufe 1-5 (unten nach oben) -> Q-Link-Position
local faderTopRow, faderBottomRow = 2, 6;   -- Reihen 3-7 des Launchpads
local popupCopyClipToArrangement = "Copy Clip To Arrangment";

-- Launchpad-Mini-MK3-Sysex (Programmer's Reference Manual), ohne F0/F7
local sysexHeader = string.char(0x00, 0x20, 0x29, 0x02, 0x0D);
local cmdLed = 0x03;                     -- LED-Specs: <Typ> <Index> <Daten>; Typ 3 = RGB 0-127
local cmdLayout = 0x00;
local cmdFeedback = 0x0A;
local cmdMode = 0x0E;                    -- 0 = Live, 1 = Programmer
local maxSpecsPerMessage = 81;

local timerIntervalMs = 50;
local blinkTicks = 5;                    -- 2 Hz
local pulseTicks = 20;                   -- spielende Clips pulsieren mit 1 s Periode
local holdTicks = 8;                     -- ab 400 ms gilt ein Pad als gehalten
local refreshTicks = 40;                 -- alle 2 s alle LEDs neu senden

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
local colourStepEmpty = { 6, 6, 6 };

------------------------------------- SHARED VARIABLES ----------------------------------------

local aperture = nil;
local ledCache = {};          -- LED-Index -> "r,g,b" zuletzt gesendet
local pendingSpecs = {};
local ticks = 0;
local blinkOn = false;
local dirty = true;
local shiftHeld = false;
local arrangeHeld = false;   -- ARR-Taste (98) gehalten
local arrangeUsed = false;   -- ARR wurde als Modifier benutzt: beim Loslassen kein Ansichtswechsel
local shiftUsed = false;      -- SHIFT (19) wurde als Shift benutzt: beim Loslassen kein "alle stoppen"
local gridListened = {};      -- Properties, auf die das Fenster gerade hoert
local trackListened = {};     -- Mute/Colour der sichtbaren Spuren
local needsRebind = false;    -- Fenster oder Spuranzahl geaendert: Listener im Timer neu binden
local pulsing = false;        -- beim letzten Zeichnen pulsierte etwas: jeden Tick neu zeichnen
local heldPads = {};          -- Note -> { column, row, since, selected } fuer Clip- und Mute-Pads
local stepMode = false;       -- Step-Modus aktiv (SHIFT + STOP)
local stepSource = nil;       -- "buttons" (MPC mit Step-Tasten) oder "pads" (MPC One)
local stepLights = {};        -- Step -> Launchpad-RGB, zuletzt gelesen
local heldSteps = {};         -- Note -> Step, solange ein Step-Pad gehalten wird
local qlinkPositions = {};    -- Q-Link-Index (0-7) -> Position 0-127, zuletzt gelesen
local lastQlink = nil;        -- zuletzt per Fader verstellter Q-Link (0-7)
local transportListened = {};

----------------------------------------- FUNCTIONS -------------------------------------------

local function resetState()
    aperture = launchpadMiniClips.clipMatrixAperture;
    ledCache = {};
    pendingSpecs = {};
    ticks = 0;
    blinkOn = false;
    dirty = true;
    shiftHeld = false;
    shiftUsed = false;
    arrangeHeld = false;
    arrangeUsed = false;
    gridListened = {};
    trackListened = {};
    transportListened = {};
    needsRebind = false;
    pulsing = false;
    heldPads = {};
    stepMode = false;
    stepSource = nil;
    stepLights = {};
    heldSteps = {};
    qlinkPositions = {};
    lastQlink = nil;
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

local function setLed(index, rgb)
    local r, g, b = clamp7(rgb[1]), clamp7(rgb[2]), clamp7(rgb[3]);
    local key = r .. "," .. g .. "," .. b;
    if ledCache[index] == key then
        return;
    end
    ledCache[index] = key;
    pendingSpecs[#pendingSpecs + 1] = string.char(3, index, r, g, b);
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

local function blink(onColour, offColour)
    if blinkOn then
        return onColour;
    end
    return offColour;
end

-- Helligkeit fuer "spielt": Dreieck zwischen 25 % und 100 % ueber pulseTicks
local function pulse(rgb)
    pulsing = true;
    local phase = ticks % pulseTicks;
    local half = pulseTicks // 2;
    local level = 0.25 + 0.75 * (1 - math.abs(phase - half) / half);
    return { rgb[1] * level, rgb[2] * level, rgb[3] * level };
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
    if stepMode then
        local nudge = (next(heldSteps) ~= nil and lastQlink ~= nil) and colourOrange or colourOff;
        setLed(ccUp, nudge);
        setLed(ccDown, nudge);
        setLed(ccLeft, colourPurple);
        setLed(ccRight, colourPurple);
    else
        setLed(ccUp, aperture.CanMoveUp.value and arrowColour or colourDim);
        setLed(ccDown, aperture.CanMoveDown.value and arrowColour or colourDim);
        setLed(ccLeft, aperture.CanMoveLeft.value and arrowColour or colourDim);
        setLed(ccRight, aperture.CanMoveRight.value and arrowColour or colourDim);
    end

    local playing = mpc.sequencer.Playing.value;
    local recordState = mpc.sequencer.RecordState.value;  -- 0 aus, 1 vorbereitet, 2 Aufnahme
    setLed(ccPlay, playing and colourGreen or colourDimGreen);
    if stepMode then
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

-- Step-Modus: Step-Licht (1-16) -> Launchpad-Position (Reihe 0: Step 1-8, Reihe 1: Step 9-16)
local function stepAtCell(column, row)
    if row > 1 then
        return nil;
    end
    return row * gridSize + column + 1;
end

local function stepCellColour(column, row)
    local step = stepAtCell(column, row);
    if step == nil then
        if not (next(heldSteps) ~= nil and row >= faderTopRow and row <= faderBottomRow) then
            return colourOff;
        end
        local position = qlinkPositions[column];
        if position == nil then
            return colourOff;                        -- keine Q-Link-Position lesbar
        end
        local level = faderBottomRow - row + 1;      -- Stufe dieses Pads
        local current = math.floor(position / 127 * 4 + 0.5) + 1;
        if level <= current then
            return column == lastQlink and colourOrange or colourCyan;
        end
        return colourDimCyan;
    end
    return stepLights[step] or colourStepEmpty;
end

local function paintAll()
    pulsing = false;
    for column = 0, gridSize - 1 do
        for row = 0, clipRows - 1 do
            if stepMode then
                setLed(cellToLed(column, row), stepCellColour(column, row));
            else
                setLed(cellToLed(column, row), clipColour(aperture.clipProperties[column][row]));
            end
        end
        setLed(cellToLed(column, muteRow), muteColour(trackAt(column)));
    end
    for row = 0, clipRows - 1 do
        setLed(sceneCCs[row + 1], sceneColour(aperture.sceneProperties[row]));
    end
    paintTop();
    flushLeds();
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
-- Listener setzen nur ein Flag; gezeichnet wird im Timer. So bleibt jeder Callback kurz.

local function markDirty()
    dirty = true;
end

local function listenTo(property, list)
    property:listen(markDirty, deviceName);
    list[#list + 1] = property;
end

local function stopListeningAll(list)
    for _, property in ipairs(list) do
        property:stopListening(deviceName);
    end
end

local function markRebind()
    needsRebind = true;
end

-- Mute und Farbe der Spuren unter den 8 Spalten
local function refreshTrackBindings()
    stopListeningAll(trackListened);
    trackListened = {};
    for column = 0, gridSize - 1 do
        local track = trackAt(column);
        if track ~= nil then
            listenTo(track.Mute, trackListened);
            listenTo(track.Colour, trackListened);
        end
    end
    dirty = true;
end

local function refreshGridBindings()
    stopListeningAll(gridListened);
    gridListened = {};
    for column = 0, gridSize - 1 do
        for row = 0, clipRows - 1 do
            local clip = aperture.clipProperties[column][row];
            listenTo(clip.State, gridListened);
            listenTo(clip.Colour, gridListened);
            listenTo(clip.Selected, gridListened);
        end
    end
    for row = 0, clipRows - 1 do
        listenTo(aperture.sceneProperties[row].State, gridListened);
        listenTo(aperture.sceneProperties[row].Colour, gridListened);
    end
    listenTo(aperture.CanMoveUp, gridListened);
    listenTo(aperture.CanMoveDown, gridListened);
    listenTo(aperture.CanMoveLeft, gridListened);
    listenTo(aperture.CanMoveRight, gridListened);
    -- Spalten zeigen andere Spuren oder Spuren kommen/gehen: Spur-Listener neu binden
    aperture.OriginX:listen(markRebind, deviceName);
    gridListened[#gridListened + 1] = aperture.OriginX;
    mpc.tracks.normalTracks.Count:listen(markRebind, deviceName);
    gridListened[#gridListened + 1] = mpc.tracks.normalTracks.Count;
    refreshTrackBindings();
    dirty = true;  -- Listener feuern nicht beim Registrieren: Zustand neu lesen
end

local function refreshTransportBindings()
    stopListeningAll(transportListened);
    transportListened = {};
    listenTo(mpc.sequencer.Playing, transportListened);
    listenTo(mpc.sequencer.RecordState, transportListened);
    listenTo(mpc.engineMode.CurrentMode, transportListened);  -- LED der ARR-Taste
    dirty = true;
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
    dirty = true;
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

-- Step-Modus ----------------------------------------------------------------------------------

-- "{ff0000}", "#ff0000", "ff0000" oder AARRGGBB -> 0xRRGGBB; nil, wenn nicht lesbar
local function parseHexColour(text)
    if type(text) ~= "string" then
        return nil;
    end
    for hex in text:gmatch("%x+") do
        if #hex == 6 or #hex == 8 then
            return tonumber(hex:sub(-6), 16);
        end
    end
    return nil;
end

-- Hat die MPC eigene Step-Tasten mit lesbaren Lichtern? Sonst (MPC One) zeigen die Pads die Steps.
local function detectStepSource()
    local ok, text = pcall(mpc.controlSurface.stepSequencer.LightRGBColour, 1);
    if ok and parseHexColour(text) ~= nil then
        return "buttons";
    end
    return "pads";
end

-- Licht von Step 1-16 lesen: RGB-Wert und Helligkeit, nil wenn nicht lesbar
local function readStepLight(step)
    if stepSource == "buttons" then
        local buttons = mpc.controlSurface.stepSequencer;
        return parseHexColour(buttons.LightRGBColour(step)), buttons.LightBrightness(step);
    end
    local pads = mpc.controlSurface.pads;
    local virtualPad = pads.CurrentBank.value * 16 + stepToPad[step];  -- 1-128
    return parseHexColour(pads.LightRGBColor(virtualPad)), pads.LightBrightness(virtualPad);
end

local function stepLightColour(rgb, level)
    if rgb == nil or type(level) ~= "number" or level < stepLitFrom or rgb == 0 then
        return colourStepEmpty;
    end
    local r, g, b = (rgb >> 16) & 0xFF, (rgb >> 8) & 0xFF, rgb & 0xFF;
    return { r / 2 * level, g / 2 * level, b / 2 * level };
end

-- Alle 16 Step-Lichter neu lesen; true, wenn sich etwas geaendert hat
local function pollStepLights()
    local changed = false;
    for step = 1, stepCount do
        local ok, rgb, level = pcall(readStepLight, step);
        local colour = ok and stepLightColour(rgb, level) or colourStepEmpty;
        local old = stepLights[step];
        if old == nil or old[1] ~= colour[1] or old[2] ~= colour[2] or old[3] ~= colour[3] then
            stepLights[step] = colour;
            changed = true;
        end
    end
    return changed;
end

-- Step-Pad gedrueckt / losgelassen: die MPC haelt den Step wie unter dem Finger. Was ein kurzer
-- Druck bewirkt (Step setzen/loeschen) und was Halten + Q-Link bewirkt, entscheidet die MPC.
local function pressStep(step)
    if stepSource == "buttons" then
        mpc.controlSurface.stepSequencer.Press(step);
    else
        mpc.controlSurface.pads.Press(stepToPad[step], 1.0);
    end
end

local function releaseStep(step)
    if stepSource == "buttons" then
        mpc.controlSurface.stepSequencer.Release(step);
    else
        mpc.controlSurface.pads.Release(stepToPad[step]);
    end
end

local function stepsHeld()
    return next(heldSteps) ~= nil;
end

local function releaseAllSteps()
    for _, step in pairs(heldSteps) do
        pcall(releaseStep, step);
    end
    heldSteps = {};
end

-- Q-Links (0-basiert); nur so viele, wie die MPC hat, hoechstens 8
local function qlinkAvailable(index)
    local ok, count = pcall(mpc.controlSurface.qlinks.GetNumQLinks);
    return ok and type(count) == "number" and index < count;
end

-- Positionen der Q-Links 1-8 lesen; true, wenn sich etwas geaendert hat
local function pollQlinkPositions()
    local changed = false;
    for index = 0, faderColumns - 1 do
        local position = nil;
        if qlinkAvailable(index) then
            local ok, value = pcall(mpc.controlSurface.qlinks[index].GetPosition);
            if ok then position = value; end
        end
        if qlinkPositions[index] ~= position then
            qlinkPositions[index] = position;
            changed = true;
        end
    end
    return changed;
end

local function showQlink(index)
    local qlink = mpc.controlSurface.qlinks[index];
    mpc.ui.ShowTUIFeedback(qlink.TargetName.value, qlink.ValueString.value);
end

-- Fader-Pad (Reihe 3-7) bei gehaltenem Step: Q-Link der Spalte auf die Stufe der Reihe setzen
local function setFader(column, row)
    if not qlinkAvailable(column) then
        return;
    end
    local level = faderBottomRow - row + 1;          -- 1 (unten) bis 5 (oben)
    mpc.controlSurface.qlinks[column].SetPosition(faderPositions[level]);
    lastQlink = column;
    showQlink(column);
    pollQlinkPositions();
end

-- ^ v bei gehaltenem Step: zuletzt benutzten Q-Link fein verstellen
local function nudgeQlink(delta)
    if lastQlink == nil or not qlinkAvailable(lastQlink) then
        return;
    end
    mpc.controlSurface.qlinks[lastQlink].Twist(delta, false);
    showQlink(lastQlink);
    pollQlinkPositions();
end

local function setStepMode(on)
    stepMode = on;
    heldPads = {};
    stepLights = {};
    releaseAllSteps();
    qlinkPositions = {};
    lastQlink = nil;
    if on then
        stepSource = detectStepSource();
        mpc.engineMode.RequestModeChange(modeStepSequencer);
        mpc.ui.ShowTUIFeedback(displayTitle, "Step mode");
        print(deviceName .. ": step mode, step lights from " .. stepSource);
        pollStepLights();
    else
        mpc.engineMode.RequestModeChange(modeClipMatrix);
        mpc.ui.ShowTUIFeedback(displayTitle, "Clip mode");
    end
    dirty = true;
end

local function stepPage(direction)
    if stepsHeld() then
        if direction == "up" then nudgeQlink(1);
        elseif direction == "down" then nudgeQlink(-1); end
        return;
    end
    if direction == "left" then
        mpc.controlSurface.stepSeqPrev.Press();
    elseif direction == "right" then
        mpc.controlSurface.stepSeqNext.Press();
    end
end

local function moveWindow(direction)
    if stepMode then
        stepPage(direction);
        return;
    end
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

local function stopPressed()
    if shiftHeld then
        shiftUsed = true;
        setStepMode(not stepMode);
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
    dirty = true;
end

-- SHIFT + Szene: spielende Clips als neue Szene an der Stelle der gedrueckten Szene einfuegen
-- (die gedrueckte Szene rutscht eine Zeile nach unten)
local function captureScene(row)
    mpc.clipMatrix.InsertRowAndCapture(aperture.ToGlobalRow(row));
    mpc.ui.ShowTUIFeedback(displayTitle, "Scene captured");
end

local function scenePressed(row)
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
    if channel ~= controlChannel then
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
    if stepMode and row ~= muteRow then
        local step = stepAtCell(column, row);
        if step ~= nil then
            heldSteps[note] = step;
            pressStep(step);
            pollQlinkPositions();
        elseif stepsHeld() and row >= faderTopRow and row <= faderBottomRow then
            setFader(column, row);
        end
    elseif row == muteRow and shiftHeld then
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
    dirty = true;
end

function launchpadMiniClips.HandleMIDINoteOff(channel, note, velocity)
    if channel == controlChannel and heldSteps[note] ~= nil then
        local step = heldSteps[note];
        heldSteps[note] = nil;
        releaseStep(step);
        dirty = true;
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
    dirty = true;
end

function launchpadMiniClips.HandleMIDICC(channel, cc, value)
    if channel ~= controlChannel then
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
        dirty = true;
    end
end

function launchpadMiniClips.HandleMIDISysex(sysexChars)
end

function launchpadMiniClips.HandleTimer()
    ticks = ticks + 1;
    if ticks % blinkTicks == 0 then
        blinkOn = not blinkOn;
        dirty = true;
    end
    if ticks % refreshTicks == 0 then
        ledCache = {};  -- alles neu senden, falls das Launchpad zwischendurch zurueckgesetzt wurde
        dirty = true;
    end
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
    if needsRebind then
        needsRebind = false;
        refreshTrackBindings();
    end
    if pulsing then
        dirty = true;
    end
    if stepMode and pollStepLights() then
        dirty = true;
    end
    if stepsHeld() and pollQlinkPositions() then
        dirty = true;
    end
    if dirty then
        dirty = false;
        paintAll();
    end
end

function launchpadMiniClips.OnLoad()
    resetState();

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

    forEachGridNote(function(note)
        launchpadMiniClips.mappings.script.AddNoteToScript(controlChannel, note);
    end);
    forEachControlCC(function(cc)
        launchpadMiniClips.mappings.script.AddCCToScript(controlChannel, cc);
    end);

    refreshTransportBindings();
    refreshGridBindings();
    paintAll();
    launchpadMiniClips.timer.Start(timerIntervalMs);

    print(deviceName .. ": loaded revision " .. scriptRevision);
    mpc.ui.ShowTUIFeedback(displayTitle, scriptRevision);
end

function launchpadMiniClips.OnUnload()
    -- Umkehrung von OnLoad
    launchpadMiniClips.timer.Stop();
    releaseAllSteps();                -- nie einen MPC-Step gedrueckt lassen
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

    aperture.Hide();

    -- Licht aus, Launchpad zurueck in den Live-Modus (Custom-Layout 1)
    turnLightsOff();
    sendDeviceCommand(cmdFeedback, 1, 1);
    sendDeviceCommand(cmdMode, 0);
    sendDeviceCommand(cmdLayout, 0x04);
end
