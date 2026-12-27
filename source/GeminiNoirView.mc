import Toybox.Activity;
import Toybox.ActivityMonitor;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;
import Toybox.SensorHistory;
import Toybox.System;
import Toybox.Time;
import Toybox.Time.Gregorian;
import Toybox.Timer;
import Toybox.UserProfile;
import Toybox.WatchUi;
import Toybox.Weather;

class GeminiNoirView extends WatchUi.WatchFace {

    private var _bgBitmap as BitmapResource?;
    private var _aodCatBitmap as BitmapResource?;
    private var _loadedSlot as Number = -1;

    // Visibility & power state (paired with System.getDisplayMode() on Venu 4)
    private var _visible as Boolean = false;
    private var _isSleeping as Boolean = false;

    // 20 FPS high-power animation timer (strictly stopped when hidden or in low power)
    private var _animTimer as Timer.Timer?;
    private var _animRunning as Boolean = false;
    private const ANIM_INTERVAL_MS = 50; // 20 FPS when wrist raised

    // Sub-second, continuous animation & phase-integrated heartbeat state
    private var _animOriginMs as Number = 0;
    private var _secAnchorMs as Number = 0;
    private var _beatMs as Number = 0;
    private var _beatPhase as Float = 0.0f;
    private var _lastClockSec as Number = -1;
    private var _lastDataMin as Number = -1;
    private var _lastDataSec as Number = -1;

    // Pre-allocated polygon buffers to avoid per-frame GC allocations at 20 FPS
    private var _star as Array<Graphics.Point2D> = [
        [0, 0], [0, 0], [0, 0], [0, 0],
        [0, 0], [0, 0], [0, 0], [0, 0]
    ];
    private var _tri as Array<Graphics.Point2D> = [[0, 0], [0, 0], [0, 0]];
    private var _bolt as Array<Graphics.Point2D> = [
        [0, 0], [0, 0], [0, 0],
        [0, 0], [0, 0], [0, 0]
    ];

    // Non-adjacent 2D AOD pixel-shift orbit (normalized units; scaled by s)
    // Both X and Y jump each minute so horizontal/vertical strokes do not stay pinned
    // on the same scanlines across consecutive minutes, preserving full crisp image quality.
    private const AOD_SHIFT_X as Array<Number> = [-9,  8, -5,  9,  0,  6, -9,  7];
    private const AOD_SHIFT_Y as Array<Number> = [-8,  5,  8, -6, -9,  8,  4, -8];

    // Cached dynamic fonts (vector fonts on Venu 4, safe fallback to system fonts)
    private var _fontTime as Graphics.FontType = Graphics.FONT_NUMBER_MILD;
    private var _fontAodTime as Graphics.FontType = Graphics.FONT_NUMBER_MILD;
    private var _fontSec as Graphics.FontType = Graphics.FONT_XTINY;
    private var _fontDate as Graphics.FontType = Graphics.FONT_XTINY;
    private var _fontStat as Graphics.FontType = Graphics.FONT_XTINY;

    // Cached settings & schedule (refreshed on minute tick or setting change)
    private var _lang as System.Language?;
    private var _unit as System.UnitsSystem?;
    private var _cachedIs24Hour as Boolean = true;
    private var _cachedBurnIn as Boolean = true;
    private var _sleepStart as Number = 1350; // fallback 22:30
    private var _wakeEnd as Number = 360;     // fallback 06:00
    private var _cachedWeekdays as Array<String>?;

    // Cached formatted strings & sensor values (avoid per-frame I/O and string formatting at 20 FPS)
    private var _hourText as String = "";
    private var _minText as String = "";
    private var _timeText as String = "";
    private var _secText as String = "00";
    private var _cachedDateStr as String = "";
    private var _cachedTempStr as String = "--°";
    private var _cachedHrVal as Number? = null;
    private var _cachedHrStr as String = "--";
    private var _cachedSteps as Number = -1;
    private var _cachedStepGoal as Number = 0;
    private var _stepsText as String = "--";
    private var _cachedStress as Number? = null;
    private var _cachedSlot as Number = 1;
    private var _isCharging as Boolean = false;
    private var _batteryPct as Number = 100;
    private var _batteryText as String = "100%";

    // Scene slot constants
    private const SLOT_MORNING = 0; // wakeTime .. wakeTime + 2.5h
    private const SLOT_DAILY   = 1; // daytime work
    private const SLOT_EAT     = 2; // 11:30 - 13:29, 18:00 - 19:29
    private const SLOT_EVENING = 3; // 19:30 - sleepTime
    private const SLOT_SLEEP   = 4; // sleepTime .. wakeTime or DND/Sleep Mode
    private const SLOT_CHARGE  = 5; // Active when plugged into charger

    // Gemini Noir palette
    private const COLOR_BG          = 0x000000;
    private const COLOR_FG          = 0xF2F2F8;
    private const COLOR_ACCENT      = 0x9B8CFF;
    private const COLOR_ACCENT_LT   = 0xCFC8FF;
    private const COLOR_ACCENT_DIM  = 0x4E467A;
    private const COLOR_ARC_TRACK   = 0x262436;
    private const COLOR_PILL_BG     = 0x0C0B16;
    private const COLOR_PILL_BORDER = 0x363152;
    private const COLOR_REST        = 0x7FD6A8; // Calm mint-sage (low stress)
    private const COLOR_CHARGE      = 0x5CE6C8; // Starlight electric mint-cyan (charging)
    private const COLOR_CHARGE_LT   = 0xC4FFF2; // Bright streaming energy wave highlight
    private const COLOR_BOLT        = 0xFFD460; // Warm electric gold lightning bolt
    private const COLOR_TEMP        = 0xF0C264; // Amber (echoes right eye / medium stress / 100% full)
    private const COLOR_HR          = 0xF2798F; // Ruby  (echoes left eye / high HR / high stress)
    private const COLOR_SWEAT       = 0x7CC4FA; // Cute anime sweatdrop blue
    private const COLOR_AOD_TIME    = 0xB8B4D4;
    private const COLOR_AOD_SUB     = 0x7A7696;

    function initialize() {
        WatchFace.initialize();
        _animTimer = new Timer.Timer();
        var nowMs = System.getTimer();
        _animOriginMs = nowMs;
        _secAnchorMs = nowMs;
        _beatMs = nowMs;
    }

    function onLayout(dc as Dc) as Void {
        var h = dc.getHeight();
        initFonts(h);
        if (_aodCatBitmap == null) {
            _aodCatBitmap = WatchUi.loadResource(Rez.Drawables.WatchAodCat) as BitmapResource;
        }
        // Strict lazy-loading: do NOT load full-screen _bgBitmap here in case initial frame is AOD
        _lastDataMin = -1;
        _lastDataSec = -1;
    }

    private function invalidateCaches() as Void {
        _lastDataMin = -1;
        _lastDataSec = -1;
        _lastClockSec = -1;
        var nowMs = System.getTimer();
        _animOriginMs = nowMs;
        _secAnchorMs = nowMs;
        _beatMs = nowMs;
        _beatPhase = 0.0f;
    }

    private function isDisplayHighPower() as Boolean {
        if (System has :getDisplayMode) {
            return System.getDisplayMode() == System.DISPLAY_MODE_HIGH_POWER;
        }
        return !_isSleeping;
    }

    function onShow() as Void {
        _visible = true;
        invalidateCaches();
        if (System has :getDisplayMode) {
            _isSleeping = (System.getDisplayMode() != System.DISPLAY_MODE_HIGH_POWER);
        } else {
            _isSleeping = false;
        }
        if (!_isSleeping && isDisplayHighPower()) {
            startAnimTimer();
        } else {
            stopAnimTimer();
        }
    }

    function onHide() as Void {
        _visible = false;
        stopAnimTimer();
    }

    function onEnterSleep() as Void {
        _isSleeping = true;
        stopAnimTimer();
        if (_visible) {
            WatchUi.requestUpdate();
        }
    }

    function onExitSleep() as Void {
        _isSleeping = false;
        if (!_visible) {
            return;
        }
        invalidateCaches();
        if (isDisplayHighPower()) {
            startAnimTimer();
        }
        WatchUi.requestUpdate();
    }

    function onAnimTick() as Void {
        if (_visible && !_isSleeping && _animRunning && isDisplayHighPower()) {
            WatchUi.requestUpdate();
        } else {
            stopAnimTimer();
        }
    }

    private function startAnimTimer() as Void {
        if (!_visible || _isSleeping || _animRunning || !isDisplayHighPower()) {
            return;
        }
        try {
            if (_animTimer == null) {
                _animTimer = new Timer.Timer();
            }
            (_animTimer as Timer.Timer).start(method(:onAnimTick), ANIM_INTERVAL_MS, true);
            _animRunning = true;
        } catch (e) {
            _animRunning = false;
        }
    }

    private function stopAnimTimer() as Void {
        if (_animTimer != null && _animRunning) {
            try {
                (_animTimer as Timer.Timer).stop();
            } catch (e) {
                // Keep _animRunning true so any stray tick retries stop()
                return;
            }
        }
        _animRunning = false;
    }

    private function initFonts(h as Number) as Void {
        _fontTime = Graphics.FONT_NUMBER_MILD;
        _fontAodTime = Graphics.FONT_NUMBER_MILD;
        _fontSec = Graphics.FONT_XTINY;
        _fontDate = Graphics.FONT_XTINY;
        _fontStat = Graphics.FONT_XTINY;

        if (Graphics has :getVectorFont) {
            var timePx = (h * 0.168f).toNumber();
            var aodTimePx = (h * 0.145f).toNumber();
            var secPx = (h * 0.074f).toNumber();
            var datePx = (h * 0.060f).toNumber();
            var timeVec = Graphics.getVectorFont({
                :face => ["BionicBold", "RobotoCondensedBold", "RobotoMedium", "YantramanavRegular"],
                :size => timePx
            });
            if (timeVec != null) {
                _fontTime = timeVec;
            }
            // Lighter-stroke font for AOD to stay comfortably under Venu 4's 10% AMOLED luminance budget
            var aodVec = Graphics.getVectorFont({
                :face => ["YantramanavRegular", "BionicMedium", "RobotoRegular"],
                :size => aodTimePx
            });
            if (aodVec != null) {
                _fontAodTime = aodVec;
            }
            var secVec = Graphics.getVectorFont({
                :face => ["BionicMedium", "RobotoMedium", "RobotoRegular"],
                :size => secPx
            });
            if (secVec != null) {
                _fontSec = secVec;
            }
            var dateVec = Graphics.getVectorFont({
                :face => ["NotoSansSCMedium", "RobotoMedium", "RobotoRegular"],
                :size => datePx
            });
            if (dateVec != null) {
                _fontDate = dateVec;
            }
        }
    }

    private function loadWeekdayCache() as Void {
        if (_cachedWeekdays != null) {
            return;
        }
        _cachedWeekdays = [
            WatchUi.loadResource(Rez.Strings.Sun) as String,
            WatchUi.loadResource(Rez.Strings.Mon) as String,
            WatchUi.loadResource(Rez.Strings.Tue) as String,
            WatchUi.loadResource(Rez.Strings.Wed) as String,
            WatchUi.loadResource(Rez.Strings.Thu) as String,
            WatchUi.loadResource(Rez.Strings.Fri) as String,
            WatchUi.loadResource(Rez.Strings.Sat) as String
        ];
    }

    private function refreshCachedData(clockTime as System.ClockTime) as Void {
        var curMin = clockTime.min;
        var curTotalMin = clockTime.hour * 60 + curMin;
        var curSec = clockTime.sec;

        if (curTotalMin == _lastDataMin && curSec == _lastDataSec) {
            return;
        }

        var devSettings = System.getDeviceSettings();
        _cachedBurnIn = devSettings.requiresBurnInProtection;

        var minChanged = (curTotalMin != _lastDataMin);

        // Reload localized weekday strings if system language changed at runtime
        if (_lang != devSettings.systemLanguage || _cachedWeekdays == null) {
            _lang = devSettings.systemLanguage;
            _cachedWeekdays = null;
            loadWeekdayCache();
            minChanged = true;
        }

        // Update cached HH, MM, HH:MM only when minute or 12/24h setting changes
        if (minChanged || _cachedIs24Hour != devSettings.is24Hour) {
            _cachedIs24Hour = devSettings.is24Hour;
            _hourText = formatHour(clockTime.hour, _cachedIs24Hour);
            _minText = curMin.format("%02d");
            _timeText = _hourText + ":" + _minText;
        }

        if (minChanged) {
            readSchedule();
            var dateInfo = Gregorian.info(Time.now(), Time.FORMAT_SHORT);
            var weekdayStr = getWeekdayLabel(dateInfo.day_of_week as Number);
            _cachedDateStr = Lang.format("$1$ $2$/$3$", [
                weekdayStr,
                (dateInfo.month as Number).format("%02d"),
                (dateInfo.day as Number).format("%02d")
            ]);
        }

        if (minChanged || _unit != devSettings.temperatureUnits) {
            _unit = devSettings.temperatureUnits;
            _cachedTempStr = getTemperatureString(devSettings.temperatureUnits);
        }

        // Check real-time battery & charging state every second so plugging/unplugging reacts immediately
        var stats = System.getSystemStats();
        var nowCharging = false;
        if (stats != null) {
            if ((stats has :charging) && stats.charging) {
                nowCharging = true;
            }
            if (stats.battery != null) {
                var pct = Math.round((stats.battery as Numeric).toFloat()).toNumber();
                if (pct < 0) {
                    pct = 0;
                } else if (pct > 100) {
                    pct = 100;
                }
                if (pct != _batteryPct) {
                    _batteryPct = pct;
                    _batteryText = pct.format("%d") + "%";
                }
            }
        }
        _isCharging = nowCharging;

        // Re-evaluate slot every second so charging or manual DND/Sleep Mode toggle responds immediately
        var priorSlot = _cachedSlot;
        var isDnd = (devSettings has :doNotDisturb) && devSettings.doNotDisturb;
        _cachedSlot = _isCharging ? SLOT_CHARGE : chooseSlot(curTotalMin, _sleepStart, _wakeEnd, isDnd);

        if (_cachedSlot == SLOT_SLEEP || _cachedSlot == SLOT_CHARGE) {
            _cachedStress = null;
        } else {
            var info = ActivityMonitor.getInfo();
            if (minChanged || priorSlot == SLOT_SLEEP || priorSlot == SLOT_CHARGE) {
                _cachedStress = queryStressScore(info);
            }
            if (info != null) {
                var steps = info.steps;
                var goal = info.stepGoal;
                _cachedSteps = (steps != null && (steps as Number) >= 0) ? (steps as Number) : -1;
                _cachedStepGoal = (goal != null && (goal as Number) > 0) ? (goal as Number) : 0;
            } else {
                _cachedSteps = -1;
                _cachedStepGoal = 0;
            }
            _stepsText = formatSteps(_cachedSteps);
        }

        _cachedHrVal = getHeartRateValue();
        _cachedHrStr = (_cachedHrVal != null) ? (_cachedHrVal as Number).format("%d") : "--";
        _secText = curSec.format("%02d");
        _lastDataMin = curTotalMin;
        _lastDataSec = curSec;
    }

    function onUpdate(dc as Dc) as Void {
        var w = dc.getWidth();
        var h = dc.getHeight();
        var cx = w / 2;
        var cy = h / 2;
        var s = h.toFloat() / 390.0f;

        if (dc has :setAntiAlias) {
            dc.setAntiAlias(true);
        }

        dc.setColor(COLOR_BG, COLOR_BG);
        dc.clear();

        // Display completely off: ensure timer stopped and skip rendering
        if ((System has :getDisplayMode) && System.getDisplayMode() == System.DISPLAY_MODE_OFF) {
            stopAnimTimer();
            return;
        }

        var clockTime = System.getClockTime();
        refreshCachedData(clockTime);

        var sec = clockTime.sec;
        var isSleepScene = (_cachedSlot == SLOT_SLEEP);
        var isChargeScene = (_cachedSlot == SLOT_CHARGE);
        var inLowPower = _isSleeping || !isDisplayHighPower();

        // AMOLED Burn-In Safe Always-On Display (AOD)
        if (inLowPower && _cachedBurnIn) {
            stopAnimTimer();
            drawAod(dc, w, h, cx, cy, s, clockTime.min, _timeText, _cachedDateStr, _cachedTempStr, _cachedHrStr, _cachedStress, isSleepScene, isChargeScene);
            return;
        }
        if (inLowPower) {
            stopAnimTimer();
        }

        // High-power smooth 20 FPS timing
        var nowMs = System.getTimer();
        if (sec != _lastClockSec) {
            _lastClockSec = sec;
            _secAnchorMs = nowMs;
        }
        var elapsedSecMs = nowMs - _secAnchorMs;
        if (elapsedSecMs < 0) {
            elapsedSecMs = 0;
        } else if (elapsedSecMs > 999) {
            elapsedSecMs = 999;
        }
        var fracSec = elapsedSecMs.toFloat() / 1000.0f;
        var smoothSec = sec.toFloat() + fracSec;

        var animDeltaMs = nowMs - _animOriginMs;
        if (animDeltaMs < 0) {
            _animOriginMs = nowMs;
            animDeltaMs = 0;
        }
        var tSec = animDeltaMs.toFloat() / 1000.0f;

        // Strict lazy-load of active scene bitmap (only when drawing active view)
        ensureSceneBitmap(_cachedSlot);
        var moodColor = getMoodColor(_cachedStress, _cachedSlot);

        // Phase-continuous real-BPM cardiac lub-dub envelope [0.0 .. 1.0] (stops when HR invalid)
        var beatAmp = computeHeartbeatAmp(nowMs, _cachedHrVal);
        // While charging off-wrist, drive twin side halo with a smooth 20 FPS energy recharge wave
        var haloAmp = isChargeScene
            ? (0.5f + 0.5f * Math.sin(tSec * 2.6f).toFloat())
            : beatAmp;

        // 1. Static rock-steady catgirl background (shifted slightly down to give larger top clock generous breathing room)
        if (_bgBitmap != null) {
            var bmp = _bgBitmap as BitmapResource;
            var baseBgOffsetY = (8.0f * s).toNumber();
            dc.drawBitmap(cx - (bmp.getWidth() / 2), cy - (bmp.getHeight() / 2) + baseBgOffsetY, bmp);
        }

        // 2. Smooth 20 FPS Heartbeat / Energy Recharge concentric pulse halo framing catgirl
        drawHeartbeatHalo(dc, cx, cy + (10.0f * s).toNumber(), (w * 0.345f).toNumber(), s, haloAmp, _cachedHrVal, moodColor);

        // 3. Silky 20 FPS outer bezel Shooting-Star Second Comet
        drawSecondComet(dc, cx, cy, (w / 2) - (5.0f * s).toNumber(), s, smoothSec, moodColor);

        // 4. Smooth 20 FPS orbiting Gemini 4-point stars + Stress / Charging anime emblem
        drawFloatingStarsAndMood(dc, w, h, s, tSec, _cachedStress, moodColor, isSleepScene, isChargeScene);

        // 5. Top Row 1: Compact Weekday & Date strictly centered on vertical axis cx
        var dateY = (h * 0.088f).toNumber();
        drawTopDateRow(dc, cx, dateY, s, _cachedDateStr, tSec, moodColor);

        // 6. Top Row 2: Larger HH:MM strictly centered on cx (colon aligns with 12-o'clock & date!) + baseline-locked :SS
        var clockCenterY = (h * 0.187f).toNumber();
        drawTopClockWithSeconds(dc, cx, clockCenterY, s, _hourText, _minText, _secText, fracSec, moodColor);

        // 7. Bottom Curved Data Dock with dark obsidian capsules for 100% contrast over art
        var sideY = (h * 0.785f).toNumber();
        var leftX = (w * 0.268f).toNumber();
        var rightX = (w * 0.732f).toNumber();

        drawTempPill(dc, leftX, sideY, s, _cachedTempStr);
        drawHrPill(dc, rightX, sideY, s, _cachedHrStr, beatAmp);

        // 8. Center-bottom: Charging Streaming Energy Dock OR Steps & Progress Arc (hidden during Sleep Mode)
        if (isChargeScene) {
            drawBottomChargeDock(dc, cx, cy, (h * 0.878f).toNumber(), (w / 2) - (10.0f * s).toNumber(), s, tSec, _batteryPct, _batteryText, moodColor);
        } else if (!isSleepScene) {
            var stepY = (h * 0.878f).toNumber();
            dc.setColor(COLOR_BG, Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx + 1, stepY + 1, _fontStat, _stepsText, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            dc.setColor(COLOR_ACCENT_LT, Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx, stepY, _fontStat, _stepsText, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

            if (_cachedSteps >= 0 && _cachedStepGoal > 0) {
                drawBottomStepArc(dc, cx, cy, (w / 2) - (10.0f * s).toNumber(), s, _cachedSteps, _cachedStepGoal, moodColor);
            }
        }
    }

    private function computeHeartbeatAmp(nowMs as Number, hrVal as Number?) as Float {
        var dt = nowMs - _beatMs;
        _beatMs = nowMs;

        // No valid HR -> stop pulsing honestly instead of faking 72 BPM
        if (hrVal == null) {
            _beatPhase = 0.0f;
            return 0.0f;
        }

        var bpm = hrVal as Number;
        if (bpm < 30 || bpm > 240) {
            _beatPhase = 0.0f;
            return 0.0f;
        }

        if (dt < 0 || dt > 1000) {
            dt = 0;
        }
        _beatPhase += dt.toFloat() * bpm.toFloat() / 60000.0f;
        _beatPhase -= Math.floor(_beatPhase).toFloat();
        var u = _beatPhase;

        // Realistic cardiac lub-dub pulse curve
        if (u < 0.20f) {
            return Math.sin((u / 0.20f) * Math.PI.toFloat()).toFloat();
        } else if (u >= 0.24f && u < 0.42f) {
            return 0.55f * Math.sin(((u - 0.24f) / 0.18f) * Math.PI.toFloat()).toFloat();
        }
        return 0.0f;
    }

    private function drawTopDateRow(
        dc as Dc,
        cx as Number,
        dateY as Number,
        s as Float,
        dateStr as String,
        tSec as Float,
        moodColor as Number
    ) as Void {
        dc.setColor(COLOR_BG, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx + 1, dateY + 1, _fontDate, dateStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(COLOR_ACCENT_LT, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, dateY, _fontDate, dateStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        // Strictly mirror-symmetric flanking stars (identical radius, distance, and synced pulse!)
        var halfDateW = dc.getTextWidthInPixels(dateStr, _fontDate) / 2;
        var starOffset = halfDateW + (11.0f * s).toNumber();
        var wave = Math.sin(tSec * 2.8f).toFloat();
        var starR = Math.round((3.8f + 1.0f * wave) * s).toNumber();
        drawTinyStar(dc, cx - starOffset, dateY, starR, moodColor);
        drawTinyStar(dc, cx + starOffset, dateY, starR, moodColor);
    }

    private function drawTopClockWithSeconds(
        dc as Dc,
        cx as Number,
        centerY as Number,
        s as Float,
        hourStr as String,
        minStr as String,
        secStr as String,
        fracSec as Float,
        accentColor as Number
    ) as Void {
        var colonW = dc.getTextWidthInPixels(":", _fontTime);
        var minW = dc.getTextWidthInPixels(minStr, _fontTime);
        var colonPad = (2.0f * s).toNumber();
        var halfColon = colonW / 2;
        var secGap = (6.0f * s).toNumber();

        // Anchor HH:MM symmetrically around exact centerline cx so ":" aligns with 12-o'clock tick & date center!
        var xHourRight = cx - halfColon - colonPad;
        var xColon = cx;
        var xMinLeft = cx + halfColon + colonPad;
        var xSecLeft = xMinLeft + minW + secGap;

        // Exact pixel baseline lock: compute shared baselineY from font ascent/height so HH, MM, and SS bottoms align on 1 line!
        var timeH = dc.getFontHeight(_fontTime);
        var timeAsc = Graphics.getFontAscent(_fontTime);
        var secAsc = Graphics.getFontAscent(_fontSec);
        var timeTopY = centerY - (timeH / 2);
        var baselineY = timeTopY + timeAsc;
        var secTopY = baselineY - secAsc;
        var colonTopY = timeTopY - (5.0f * s).toNumber();

        // Crisp dark shadow
        var sh = (2.0f * s).toNumber();
        dc.setColor(COLOR_BG, Graphics.COLOR_TRANSPARENT);
        dc.drawText(xHourRight + sh, timeTopY + sh, _fontTime, hourStr, Graphics.TEXT_JUSTIFY_RIGHT);
        dc.drawText(xColon + sh, colonTopY + sh, _fontTime, ":", Graphics.TEXT_JUSTIFY_CENTER);
        dc.drawText(xMinLeft + sh, timeTopY + sh, _fontTime, minStr, Graphics.TEXT_JUSTIFY_LEFT);
        dc.drawText(xSecLeft + 1, secTopY + 1, _fontSec, secStr, Graphics.TEXT_JUSTIFY_LEFT);

        // Foreground HH:MM + gentle half-second pulsing colon + baseline-aligned live SS
        dc.setColor(COLOR_FG, Graphics.COLOR_TRANSPARENT);
        dc.drawText(xHourRight, timeTopY, _fontTime, hourStr, Graphics.TEXT_JUSTIFY_RIGHT);
        dc.setColor((fracSec < 0.5f) ? COLOR_ACCENT_LT : accentColor, Graphics.COLOR_TRANSPARENT);
        dc.drawText(xColon, colonTopY, _fontTime, ":", Graphics.TEXT_JUSTIFY_CENTER);
        dc.setColor(COLOR_FG, Graphics.COLOR_TRANSPARENT);
        dc.drawText(xMinLeft, timeTopY, _fontTime, minStr, Graphics.TEXT_JUSTIFY_LEFT);

        dc.setColor(COLOR_ACCENT_LT, Graphics.COLOR_TRANSPARENT);
        dc.drawText(xSecLeft, secTopY, _fontSec, secStr, Graphics.TEXT_JUSTIFY_LEFT);
    }

    private function drawTempPill(dc as Dc, centerX as Number, centerY as Number, s as Float, tempStr as String) as Void {
        var textW = dc.getTextWidthInPixels(tempStr, _fontStat);
        var iconW = (14.0f * s).toNumber();
        var gap = (5.0f * s).toNumber();
        var padX = (10.0f * s).toNumber();
        var pillW = iconW + gap + textW + (padX * 2);
        var pillH = (31.0f * s).toNumber();
        var pillX = centerX - (pillW / 2);
        var pillY = centerY - (pillH / 2);
        var radius = pillH / 2;

        dc.setColor(COLOR_PILL_BG, Graphics.COLOR_TRANSPARENT);
        dc.fillRoundedRectangle(pillX, pillY, pillW, pillH, radius);
        dc.setPenWidth(1);
        dc.setColor(COLOR_PILL_BORDER, Graphics.COLOR_TRANSPARENT);
        dc.drawRoundedRectangle(pillX, pillY, pillW, pillH, radius);

        var iconX = pillX + padX + (iconW / 2);
        drawThermometerIcon(dc, iconX, centerY, s, COLOR_TEMP);

        dc.setColor(COLOR_FG, Graphics.COLOR_TRANSPARENT);
        dc.drawText(pillX + padX + iconW + gap, centerY, _fontStat, tempStr, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    private function drawHrPill(dc as Dc, centerX as Number, centerY as Number, s as Float, hrStr as String, beatAmp as Float) as Void {
        var textW = dc.getTextWidthInPixels(hrStr, _fontStat);
        var iconW = (15.0f * s).toNumber();
        var gap = (5.0f * s).toNumber();
        var padX = (10.0f * s).toNumber();
        var pillW = iconW + gap + textW + (padX * 2);
        var pillH = (31.0f * s).toNumber();
        var pillX = centerX - (pillW / 2);
        var pillY = centerY - (pillH / 2);
        var radius = pillH / 2;

        dc.setColor(COLOR_PILL_BG, Graphics.COLOR_TRANSPARENT);
        dc.fillRoundedRectangle(pillX, pillY, pillW, pillH, radius);
        dc.setPenWidth(1);
        dc.setColor(COLOR_PILL_BORDER, Graphics.COLOR_TRANSPARENT);
        dc.drawRoundedRectangle(pillX, pillY, pillW, pillH, radius);

        var iconX = pillX + padX + (iconW / 2);
        drawHeartIcon(dc, iconX, centerY, s, COLOR_HR, beatAmp);

        dc.setColor(COLOR_FG, Graphics.COLOR_TRANSPARENT);
        dc.drawText(pillX + padX + iconW + gap, centerY, _fontStat, hrStr, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    private function drawSecondComet(
        dc as Dc,
        cx as Number,
        cy as Number,
        radius as Number,
        s as Float,
        smoothSec as Float,
        accentColor as Number
    ) as Void {
        // Compute head once, then generate 7 trailing stardust dots via 2D rotation recurrence (-0.16s = -0.96 deg per step)
        var ang = ((smoothSec * 6.0f) - 90.0f) * Math.PI.toFloat() / 180.0f;
        var hx = radius.toFloat() * Math.cos(ang).toFloat();
        var hy = radius.toFloat() * Math.sin(ang).toFloat();

        var cosStep = 0.99985964f;
        var sinStep = 0.01675438f;
        var rx = hx;
        var ry = hy;
        for (var j = 0; j < 7; j++) {
            var tx = rx * cosStep + ry * sinStep;
            ry = ry * cosStep - rx * sinStep;
            rx = tx;
        }

        // Draw far-to-near so brighter closer trail dots layer cleanly on top
        for (var i = 7; i >= 1; i--) {
            var px = cx + Math.round(rx).toNumber();
            var py = cy + Math.round(ry).toNumber();
            var nx = rx * cosStep - ry * sinStep;
            ry = ry * cosStep + rx * sinStep;
            rx = nx;

            var col = COLOR_ARC_TRACK;
            var dotR = Math.round(1.0f * s).toNumber();
            if (i <= 2) {
                col = COLOR_ACCENT_LT;
                dotR = Math.round(2.4f * s).toNumber();
            } else if (i <= 4) {
                col = accentColor;
                dotR = Math.round(1.8f * s).toNumber();
            } else if (i <= 6) {
                col = COLOR_ACCENT_DIM;
                dotR = Math.round(1.3f * s).toNumber();
            }
            if (dotR < 1) {
                dotR = 1;
            }
            dc.setColor(col, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(px, py, dotR);
        }

        // Bright glowing comet head
        var sx = cx + Math.round(hx).toNumber();
        var sy = cy + Math.round(hy).toNumber();

        dc.setColor(accentColor, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(sx, sy, Math.round(4.2f * s).toNumber());
        dc.setColor(COLOR_FG, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(sx, sy, Math.round(2.6f * s).toNumber());
    }

    private function drawHeartbeatHalo(
        dc as Dc,
        cx as Number,
        cy as Number,
        baseR as Number,
        s as Float,
        beatAmp as Float,
        hrVal as Number?,
        moodColor as Number
    ) as Void {
        var isElevated = (hrVal != null && (hrVal as Number) >= 105);
        var haloColor = isElevated ? COLOR_HR : moodColor;
        var pulseExpand = Math.round(beatAmp * 7.0f * s).toNumber();
        var outerR = baseR + pulseExpand;

        // Soft outer echo arc during systolic peak
        if (beatAmp > 0.25f) {
            dc.setPenWidth(1);
            dc.setColor(COLOR_ACCENT_DIM, Graphics.COLOR_TRANSPARENT);
            dc.drawArc(cx, cy, outerR + (5.0f * s).toNumber(), Graphics.ARC_COUNTER_CLOCKWISE, 156, 204);
            dc.drawArc(cx, cy, outerR + (5.0f * s).toNumber(), Graphics.ARC_COUNTER_CLOCKWISE, 336, 24);
        }

        dc.setPenWidth((isElevated || beatAmp > 0.55f) ? 2 : 1);
        dc.setColor(haloColor, Graphics.COLOR_TRANSPARENT);
        // Twin side arcs framing her silhouette cleanly between top clock & bottom dock
        dc.drawArc(cx, cy, outerR, Graphics.ARC_COUNTER_CLOCKWISE, 155, 205);
        dc.drawArc(cx, cy, outerR, Graphics.ARC_COUNTER_CLOCKWISE, 335, 25);
        dc.setPenWidth(1);
    }

    private function drawFloatingStarsAndMood(
        dc as Dc,
        w as Number,
        h as Number,
        s as Float,
        tSec as Float,
        stressVal as Number?,
        moodColor as Number,
        isSleepScene as Boolean,
        isChargeScene as Boolean
    ) as Void {
        // Silky 20 FPS orbiting Gemini 4-point stars pushed slightly outward to frame her cleanly
        var sBobA = Math.round(Math.sin(tSec * 1.8f).toFloat() * 5.0f * s).toNumber();
        var sBobB = Math.round(Math.sin(tSec * 1.8f + 2.2f).toFloat() * 5.0f * s).toNumber();
        var rA = Math.round((5.8f + 1.8f * Math.sin(tSec * 3.2f).toFloat()) * s).toNumber();
        var rB = Math.round((5.8f + 1.8f * Math.sin(tSec * 3.2f + 1.7f).toFloat()) * s).toNumber();

        drawTinyStar(dc, (w * 0.145f).toNumber(), (h * 0.555f).toNumber() + sBobA, rA, COLOR_ACCENT_LT);
        drawTinyStar(dc, (w * 0.855f).toNumber(), (h * 0.445f).toNumber() + sBobB, rB, moodColor);

        if (isSleepScene) {
            return;
        }

        // Stress or Charging anime emblem floating beside her upper-left cat ear
        var emoteX = (w * 0.195f).toNumber();
        var emoteY = (h * 0.355f).toNumber();

        if (isChargeScene) {
            var floatY = emoteY + Math.round(Math.sin(tSec * 3.4f).toFloat() * 2.5f * s).toNumber();
            var boltScale = s * (1.0f + 0.10f * Math.sin(tSec * 5.0f).toFloat());
            drawBoltIcon(dc, emoteX, floatY, boltScale, COLOR_BOLT);
            var spR = Math.round((3.4f + 1.0f * Math.sin(tSec * 4.0f).toFloat()) * s).toNumber();
            drawTinyStar(dc, emoteX - (11.0f * s).toNumber(), emoteY + (10.0f * s).toNumber(), spR, moodColor);
            return;
        }

        if (stressVal != null && (stressVal as Number) > 75) {
            // High stress (>75): Smooth pulsing anime anger/alert mark
            var sz = Math.round((6.0f + 1.8f * Math.sin(tSec * 7.5f).toFloat()) * s).toNumber();
            drawAngerMark(dc, emoteX, emoteY, sz, COLOR_HR);
        } else if (stressVal != null && (stressVal as Number) > 50) {
            // Medium stress (51-75): Smooth floating anime sweatdrop
            var dropY = emoteY + Math.round(Math.sin(tSec * 3.5f).toFloat() * 2.5f * s).toNumber();
            drawSweatDrop(dc, emoteX, dropY, s, COLOR_SWEAT);
        } else if (stressVal != null && (stressVal as Number) <= 25) {
            // Relaxed (0-25): Calm twin healing sparkles in mint-lavender
            var r1 = Math.round((5.0f + 1.4f * Math.sin(tSec * 2.8f).toFloat()) * s).toNumber();
            var r2 = Math.round((3.2f - 0.8f * Math.sin(tSec * 2.8f).toFloat()) * s).toNumber();
            drawTinyStar(dc, emoteX, emoteY, r1, COLOR_REST);
            drawTinyStar(dc, emoteX - (10.0f * s).toNumber(), emoteY + (10.0f * s).toNumber(), r2, COLOR_ACCENT_LT);
        }
    }

    private function drawSweatDrop(dc as Dc, x as Number, y as Number, s as Float, color as Number) as Void {
        var r = Math.round(4.5f * s).toNumber();
        var topOff = Math.round(6.0f * s).toNumber();
        var midOff = Math.round(3.0f * s).toNumber();
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(x, y + midOff + 1, r);
        drawTriangle(dc, x, y - topOff, x - r, y + midOff, x + r, y + midOff);
        dc.setColor(COLOR_FG, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(x - (2.0f * s).toNumber(), y + midOff, 1);
    }

    private function drawAngerMark(dc as Dc, x as Number, y as Number, r as Number, color as Number) as Void {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(2);
        dc.drawLine(x - r, y - 2, x - 2, y - 2);
        dc.drawLine(x - 2, y - 2, x - 2, y - r);
        dc.drawLine(x + r, y - 2, x + 2, y - 2);
        dc.drawLine(x + 2, y - 2, x + 2, y - r);
        dc.drawLine(x - r, y + 2, x - 2, y + 2);
        dc.drawLine(x - 2, y + 2, x - 2, y + r);
        dc.drawLine(x + r, y + 2, x + 2, y + 2);
        dc.drawLine(x + 2, y + 2, x + 2, y + r);
        dc.setPenWidth(1);
    }

    private function drawBottomChargeDock(
        dc as Dc,
        cx as Number,
        cy as Number,
        labelY as Number,
        radius as Number,
        s as Float,
        tSec as Float,
        pct as Number,
        pctStr as String,
        accentColor as Number
    ) as Void {
        // 1. Optically centered [⚡ 86%] label above the charging arc
        var textW = dc.getTextWidthInPixels(pctStr, _fontStat);
        var boltW = Math.round(11.0f * s).toNumber();
        var gap = Math.round(4.0f * s).toNumber();
        var groupW = boltW + gap + textW;
        var startX = cx - (groupW / 2);
        var boltPulse = (pct >= 100) ? s : (s * (1.0f + 0.12f * Math.sin(tSec * 5.2f).toFloat()));

        drawBoltIcon(dc, startX + (boltW / 2), labelY, boltPulse, COLOR_BOLT);
        dc.setColor(COLOR_BG, Graphics.COLOR_TRANSPARENT);
        dc.drawText(startX + boltW + gap + 1, labelY + 1, _fontStat, pctStr, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor((pct >= 100) ? COLOR_BOLT : COLOR_CHARGE_LT, Graphics.COLOR_TRANSPARENT);
        dc.drawText(startX + boltW + gap, labelY, _fontStat, pctStr, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);

        // 2. Streaming 20 FPS energy progress arc
        var startDeg = 232;
        var endDeg = 308;
        var span = endDeg - startDeg;
        var penW = Math.round(5.0f * s).toNumber();
        if (penW < 3) {
            penW = 3;
        }

        dc.setPenWidth(penW);
        dc.setColor(COLOR_ARC_TRACK, Graphics.COLOR_TRANSPARENT);
        dc.drawArc(cx, cy, radius, Graphics.ARC_COUNTER_CLOCKWISE, startDeg, endDeg);

        var clamped = (pct < 0) ? 0 : ((pct > 100) ? 100 : pct);
        var sweep = Math.round(span.toFloat() * (clamped.toFloat() / 100.0f)).toNumber();
        if (sweep > 0) {
            dc.setColor(accentColor, Graphics.COLOR_TRANSPARENT);
            dc.drawArc(cx, cy, radius, Graphics.ARC_COUNTER_CLOCKWISE, startDeg, startDeg + sweep);

            if (clamped < 100 && sweep >= 4) {
                // 20 FPS streaming highlight wave + glowing energy spark travelling along filled arc
                var cyc = tSec * 0.85f;
                var u = cyc - Math.floor(cyc).toFloat(); // [0.0 .. 1.0)
                var headOff = (u * sweep.toFloat()).toNumber();
                var segStart = startDeg + headOff - 6;
                if (segStart < startDeg) {
                    segStart = startDeg;
                }
                var segEnd = startDeg + headOff;
                if (segEnd > segStart) {
                    dc.setColor(COLOR_CHARGE_LT, Graphics.COLOR_TRANSPARENT);
                    dc.drawArc(cx, cy, radius, Graphics.ARC_COUNTER_CLOCKWISE, segStart, segEnd);
                }

                // Glowing spark orb at the streaming wave front (Garmin CCW deg: 0=3 o'clock, 270=6 o'clock)
                var orbRad = -(startDeg + headOff).toFloat() * Math.PI.toFloat() / 180.0f;
                var ox = cx + Math.round(radius.toFloat() * Math.cos(orbRad).toFloat()).toNumber();
                var oy = cy + Math.round(radius.toFloat() * Math.sin(orbRad).toFloat()).toNumber();
                dc.setColor(COLOR_CHARGE_LT, Graphics.COLOR_TRANSPARENT);
                dc.fillCircle(ox, oy, Math.round(3.6f * s).toNumber());
                dc.setColor(COLOR_FG, Graphics.COLOR_TRANSPARENT);
                dc.fillCircle(ox, oy, Math.round(2.0f * s).toNumber());
            } else if (clamped >= 100) {
                // Full charge: twin golden starlight sparkles flanking the completed energy bar
                var leftRad = -227.0f * Math.PI.toFloat() / 180.0f;
                var rightRad = -313.0f * Math.PI.toFloat() / 180.0f;
                var starR = Math.round((3.5f + 1.0f * Math.sin(tSec * 3.5f).toFloat()) * s).toNumber();
                drawTinyStar(dc, cx + Math.round(radius.toFloat() * Math.cos(leftRad).toFloat()).toNumber(), cy + Math.round(radius.toFloat() * Math.sin(leftRad).toFloat()).toNumber(), starR, COLOR_BOLT);
                drawTinyStar(dc, cx + Math.round(radius.toFloat() * Math.cos(rightRad).toFloat()).toNumber(), cy + Math.round(radius.toFloat() * Math.sin(rightRad).toFloat()).toNumber(), starR, COLOR_BOLT);
            }
        }
        dc.setPenWidth(1);
    }

    private function drawBoltIcon(dc as Dc, x as Number, y as Number, scale as Float, color as Number) as Void {
        var hTop = Math.round(8.0f * scale).toNumber();
        var wMid = Math.round(4.8f * scale).toNumber();
        var wIn = Math.round(1.0f * scale).toNumber();
        var yMid = Math.round(1.2f * scale).toNumber();
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        setPt(_bolt, 0, x + wIn, y - hTop);
        setPt(_bolt, 1, x - wMid, y + yMid);
        setPt(_bolt, 2, x - 1, y + yMid);
        setPt(_bolt, 3, x - wIn, y + hTop);
        setPt(_bolt, 4, x + wMid, y - yMid);
        setPt(_bolt, 5, x + 1, y - yMid);
        dc.fillPolygon(_bolt);
    }

    private function drawBottomStepArc(
        dc as Dc,
        cx as Number,
        cy as Number,
        radius as Number,
        s as Float,
        steps as Number,
        goal as Number,
        accentColor as Number
    ) as Void {
        var startDeg = 232;
        var endDeg = 308;
        var span = endDeg - startDeg;
        var penW = Math.round(4.5f * s).toNumber();
        if (penW < 3) {
            penW = 3;
        }

        dc.setPenWidth(penW);
        dc.setColor(COLOR_ARC_TRACK, Graphics.COLOR_TRANSPARENT);
        dc.drawArc(cx, cy, radius, Graphics.ARC_COUNTER_CLOCKWISE, startDeg, endDeg);

        if (steps > 0 && goal > 0) {
            var ratio = steps.toFloat() / goal.toFloat();
            if (ratio > 1.0f) {
                ratio = 1.0f;
            }
            var sweep = Math.round(span.toFloat() * ratio).toNumber();
            if (sweep > 0) {
                dc.setColor(accentColor, Graphics.COLOR_TRANSPARENT);
                dc.drawArc(cx, cy, radius, Graphics.ARC_COUNTER_CLOCKWISE, startDeg, startDeg + sweep);
            }
        }
        dc.setPenWidth(1);
    }

    private function drawAod(
        dc as Dc,
        w as Number,
        h as Number,
        cx as Number,
        cy as Number,
        s as Float,
        minute as Number,
        timeStr as String,
        dateStr as String,
        tempStr as String,
        hrStr as String,
        stressVal as Number?,
        isSleepScene as Boolean,
        isChargeScene as Boolean
    ) as Void {
        // Non-adjacent 2D pixel-shift every minute (keeps crisp full-resolution line art without scanline artifacts,
        // while Venu 4 enforces the 10% luminance cap and our dimmed AOD sits safely around ~5% luminance).
        var idx = minute % AOD_SHIFT_X.size();
        var dx = Math.round(AOD_SHIFT_X[idx].toFloat() * s).toNumber();
        var dy = Math.round(AOD_SHIFT_Y[idx].toFloat() * s).toNumber();
        var x = cx + dx;

        // Top AOD clock (dynamic safe width prevents circular bezel clipping on fallback fonts)
        dc.setColor(COLOR_AOD_TIME, Graphics.COLOR_TRANSPARENT);
        drawAodSafeText(dc, x, (h * 0.165f).toNumber() + dy, _fontAodTime, timeStr, timeStr, (w * 0.52f).toNumber(), Graphics.FONT_NUMBER_MILD);

        // Center crisp monoline vector catgirl (~6.5% lit pixels, dimmed lavender)
        if (_aodCatBitmap != null) {
            var aodBmp = _aodCatBitmap as BitmapResource;
            dc.drawBitmap(x - (aodBmp.getWidth() / 2), cy - (aodBmp.getHeight() / 2) + (4.0f * s).toNumber() + dy, aodBmp);
        }

        // Tiny stress or charging emblem beside cat ear in AOD (omitted in Sleep Mode)
        if (isChargeScene) {
            drawBoltIcon(dc, x - (w * 0.19f).toNumber(), (h * 0.355f).toNumber() + dy, s * 0.85f, COLOR_CHARGE);
        } else if (!isSleepScene && stressVal != null) {
            var aodMood = getMoodColor(stressVal, _cachedSlot);
            drawTinyStar(dc, x - (w * 0.19f).toNumber(), (h * 0.355f).toNumber() + dy, Math.round(4.0f * s).toNumber(), aodMood);
        }

        // Bottom AOD date/temp & steps/HR or charging summary with circular-chord-safe width clamping
        dc.setColor(COLOR_AOD_SUB, Graphics.COLOR_TRANSPARENT);
        var line1Full = dateStr + "  " + tempStr;
        var line1Compact = dateStr + " " + tempStr;
        drawAodSafeText(dc, x, (h * 0.790f).toNumber() + dy, _fontDate, line1Full, line1Compact, (w * 0.62f).toNumber(), Graphics.FONT_XTINY);

        var line2Y = (h * 0.875f).toNumber() + dy;
        if (isChargeScene) {
            var chgText = _batteryText;
            var chgW = dc.getTextWidthInPixels(chgText, _fontDate);
            var bW = Math.round(9.0f * s).toNumber();
            var bGap = Math.round(4.0f * s).toNumber();
            var startBx = x - ((bW + bGap + chgW) / 2);
            drawBoltIcon(dc, startBx + (bW / 2), line2Y, s * 0.75f, COLOR_CHARGE);
            dc.setColor(COLOR_AOD_TIME, Graphics.COLOR_TRANSPARENT);
            dc.drawText(startBx + bW + bGap, line2Y, _fontDate, chgText, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        } else {
            var hrLabel = hrStr + " bpm";
            var line2Full = isSleepScene ? hrLabel : (_stepsText + "  |  " + hrLabel);
            var line2Compact = isSleepScene ? hrStr : (_stepsText + " | " + hrStr);
            drawAodSafeText(dc, x, line2Y, _fontDate, line2Full, line2Compact, (w * 0.50f).toNumber(), Graphics.FONT_XTINY);
        }
    }

    private function drawAodSafeText(
        dc as Dc,
        x as Number,
        y as Number,
        font as Graphics.FontType,
        fullStr as String,
        compactStr as String,
        maxW as Number,
        fallbackFont as Graphics.FontType
    ) as Void {
        var text = fullStr;
        var useFont = font;
        if (dc.getTextWidthInPixels(text, useFont) > maxW) {
            text = compactStr;
        }
        if (dc.getTextWidthInPixels(text, useFont) > maxW) {
            useFont = fallbackFont;
        }
        if (dc.getTextWidthInPixels(text, useFont) > maxW) {
            text = "--";
        }
        dc.drawText(x, y, useFont, text, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    private function setPt(p as Array<Graphics.Point2D>, i as Number, x as Number, y as Number) as Void {
        p[i][0] = x;
        p[i][1] = y;
    }

    private function drawTriangle(dc as Dc, x1 as Number, y1 as Number, x2 as Number, y2 as Number, x3 as Number, y3 as Number) as Void {
        setPt(_tri, 0, x1, y1);
        setPt(_tri, 1, x2, y2);
        setPt(_tri, 2, x3, y3);
        dc.fillPolygon(_tri);
    }

    private function drawTinyStar(dc as Dc, x as Number, y as Number, r as Number, color as Number) as Void {
        if (r < 2) {
            r = 2;
        }
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        setPt(_star, 0, x, y - r);
        setPt(_star, 1, x + 1, y - 1);
        setPt(_star, 2, x + r, y);
        setPt(_star, 3, x + 1, y + 1);
        setPt(_star, 4, x, y + r);
        setPt(_star, 5, x - 1, y + 1);
        setPt(_star, 6, x - r, y);
        setPt(_star, 7, x - 1, y - 1);
        dc.fillPolygon(_star);
    }

    private function drawThermometerIcon(dc as Dc, x as Number, y as Number, s as Float, color as Number) as Void {
        var bw = Math.round(5.0f * s).toNumber();
        var bh = Math.round(11.0f * s).toNumber();
        var br = Math.round(3.5f * s).toNumber();
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(2);
        dc.drawRoundedRectangle(x - (bw / 2), y - Math.round(8.5f * s).toNumber(), bw, bh, 2);
        dc.fillCircle(x, y + Math.round(4.5f * s).toNumber(), br);
        dc.drawLine(x, y - Math.round(3.0f * s).toNumber(), x, y + Math.round(3.5f * s).toNumber());
        dc.setPenWidth(1);
    }

    private function drawHeartIcon(dc as Dc, x as Number, y as Number, s as Float, color as Number, beatAmp as Float) as Void {
        var scale = s * (1.0f + 0.22f * beatAmp);
        var r = Math.round(3.2f * scale).toNumber();
        var offsetX = Math.round(2.8f * scale).toNumber();
        var wHalf = Math.round(6.0f * scale).toNumber();
        var tipY = Math.round(6.5f * scale).toNumber();
        var topY = y - Math.round(2.0f * scale).toNumber();
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(x - offsetX, topY, r);
        dc.fillCircle(x + offsetX, topY, r);
        drawTriangle(dc, x - wHalf, y - 1, x + wHalf, y - 1, x, y + tipY);
    }

    private function readSchedule() as Void {
        _sleepStart = 1350; // coherent default pair: 22:30 - 06:00
        _wakeEnd = 360;
        if (Toybox has :UserProfile) {
            var p = UserProfile.getProfile();
            if (p != null) {
                var st = p.sleepTime;
                var wt = p.wakeTime;
                if (st != null && wt != null) {
                    _sleepStart = ((st.value() / 60) % 1440 + 1440) % 1440;
                    _wakeEnd = ((wt.value() / 60) % 1440 + 1440) % 1440;
                }
            }
        }
    }

    // Modular schedule resolver: supports normal, after-midnight, night-shift, and disabled (st == wt) schedules
    private function chooseSlot(m as Number, st as Number, wt as Number, dnd as Boolean) as Number {
        if (dnd) {
            return SLOT_SLEEP;
        }
        var sinceWake = (m - wt + 1440) % 1440;
        if (st != wt) {
            var awakeSpan = (st - wt + 1440) % 1440;
            if (sinceWake >= awakeSpan) {
                return SLOT_SLEEP;
            }
            if (sinceWake < 150) {
                return SLOT_MORNING;
            }
        }
        if ((m >= 690 && m < 810) || (m >= 1080 && m < 1170)) {
            return SLOT_EAT;
        }
        var eveningDue = (st == wt) ? (m >= 1170) : (sinceWake >= (1170 - wt + 1440) % 1440);
        if (eveningDue) {
            return SLOT_EVENING;
        }
        return SLOT_DAILY;
    }

    private function ensureSceneBitmap(slot as Number) as Void {
        if (slot == _loadedSlot && _bgBitmap != null) {
            return;
        }
        _bgBitmap = null;
        var resId = Rez.Drawables.WatchBg;
        if (slot == SLOT_MORNING) {
            resId = Rez.Drawables.WatchBgMorning;
        } else if (slot == SLOT_EAT) {
            resId = Rez.Drawables.WatchBgEat;
        } else if (slot == SLOT_EVENING) {
            resId = Rez.Drawables.WatchBgEvening;
        } else if (slot == SLOT_SLEEP) {
            resId = Rez.Drawables.WatchBgSleep;
        } else if (slot == SLOT_CHARGE) {
            resId = Rez.Drawables.WatchBgCharge;
        }
        _bgBitmap = WatchUi.loadResource(resId) as BitmapResource;
        _loadedSlot = slot;
    }

    private function getMoodColor(stressVal as Number?, slot as Number) as Number {
        if (slot == SLOT_CHARGE) {
            return (_batteryPct >= 100) ? COLOR_BOLT : COLOR_CHARGE;
        }
        if (stressVal != null) {
            var sv = stressVal as Number;
            if (sv > 75) {
                return COLOR_HR;
            } else if (sv > 50) {
                return COLOR_TEMP;
            } else if (sv <= 25) {
                return COLOR_REST;
            }
        }
        if (slot == SLOT_MORNING || slot == SLOT_EAT) {
            return COLOR_TEMP;
        } else if (slot == SLOT_EVENING) {
            return 0xC084FC;
        } else if (slot == SLOT_SLEEP) {
            return 0x8177E8;
        }
        return COLOR_ACCENT;
    }

    private function formatHour(hour as Number, is24Hour as Boolean) as String {
        if (!is24Hour) {
            var h12 = hour % 12;
            if (h12 == 0) {
                h12 = 12;
            }
            return h12.format("%02d");
        }
        return hour.format("%02d");
    }

    private function getWeekdayLabel(dow as Number) as String {
        var idx = dow - 1;
        if (_cachedWeekdays != null) {
            var arr = _cachedWeekdays as Array<String>;
            if (idx < 0 || idx >= arr.size()) {
                idx = 0;
            }
            return arr[idx];
        }
        return "";
    }

    private function getTemperatureString(tempUnits as System.UnitsSystem) as String {
        var cond = Weather.getCurrentConditions();
        if (cond != null && cond.temperature != null) {
            var c = (cond.temperature as Numeric).toFloat();
            if (!(c >= -100.0f && c <= 80.0f)) {
                return "--°";
            }
            if (tempUnits == System.UNIT_STATUTE) {
                var f = Math.round((c * 9.0f) / 5.0f + 32.0f).toNumber();
                return f.format("%d") + "°";
            }
            return Math.round(c).toNumber().format("%d") + "°";
        }
        return "--°";
    }

    private function formatSteps(steps as Number) as String {
        if (steps < 0) {
            return "--";
        }
        if (steps >= 1000000) {
            return "999k+";
        }
        if (steps >= 1000) {
            var k = steps / 1000;
            var rem = steps % 1000;
            return k.format("%d") + "," + rem.format("%03d");
        }
        return steps.format("%d");
    }

    private function isValidHr(n as Number?) as Boolean {
        return n != null && (n as Number) > 0 && (n as Number) < ActivityMonitor.INVALID_HR_SAMPLE;
    }

    private function isRecent(stamp as Time.Moment?, maxSec as Number) as Boolean {
        if (stamp == null) {
            return false;
        }
        var age = Time.now().value() - (stamp as Time.Moment).value();
        return age >= -5 && age <= maxSec;
    }

    private function getHeartRateValue() as Number? {
        var actInfo = Activity.getActivityInfo();
        if (actInfo != null && isValidHr(actInfo.currentHeartRate)) {
            return actInfo.currentHeartRate as Number;
        }
        var iter = ActivityMonitor.getHeartRateHistory(1, true);
        if (iter != null) {
            var sample = iter.next();
            if (sample != null && isValidHr(sample.heartRate) && isRecent(sample.when, 120)) {
                return sample.heartRate as Number;
            }
        }
        return null;
    }

    private function queryStressScore(info as ActivityMonitor.Info?) as Number? {
        if (info != null && (info has :stressScore)) {
            var sv = info.stressScore;
            if (sv != null) {
                var svNum = (sv as Numeric).toNumber();
                if (svNum >= 0 && svNum <= 100) {
                    return svNum;
                }
            }
        }
        if ((Toybox has :SensorHistory) && (Toybox.SensorHistory has :getStressHistory)) {
            var iter = SensorHistory.getStressHistory({ :period => 1, :order => SensorHistory.ORDER_NEWEST_FIRST });
            if (iter != null) {
                var sample = iter.next();
                if (sample != null && sample.data != null && isRecent(sample.when, 300)) {
                    var v = Math.round((sample.data as Numeric).toFloat()).toNumber();
                    if (v >= 0 && v <= 100) {
                        return v;
                    }
                }
            }
        }
        return null;
    }
}
