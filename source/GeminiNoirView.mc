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
    private var _isSleeping as Boolean = false;

    // 20 FPS high-power animation timer (strictly stopped during sleep/AOD)
    private var _animTimer as Timer.Timer?;
    private var _animRunning as Boolean = false;
    private const ANIM_INTERVAL_MS = 50; // 20 FPS when wrist raised

    // Sub-second & continuous animation clock anchors (from System.getTimer())
    private var _animOriginMs as Number = 0;
    private var _secAnchorMs as Number = 0;
    private var _lastClockSec as Number = -1;
    private var _lastDataMin as Number = -1;
    private var _lastDataSec as Number = -1;

    // Cached dynamic fonts (vector fonts on Venu 4, safe fallback to system fonts)
    private var _fontTime as Graphics.FontType = Graphics.FONT_NUMBER_MILD;
    private var _fontSec as Graphics.FontType = Graphics.FONT_XTINY;
    private var _fontDate as Graphics.FontType = Graphics.FONT_XTINY;
    private var _fontStat as Graphics.FontType = Graphics.FONT_XTINY;

    // Cached slow-changing sensor / calendar / profile values (avoid per-frame I/O at 20 FPS)
    private var _cachedDateStr as String = "";
    private var _cachedTempStr as String = "--°";
    private var _cachedHrVal as Number? = null;
    private var _cachedHrStr as String = "--";
    private var _cachedSteps as Number = 0;
    private var _cachedStepGoal as Number = 8000;
    private var _cachedStress as Number? = null;
    private var _cachedSlot as Number = 1;
    private var _cachedIs24Hour as Boolean = true;
    private var _cachedBurnIn as Boolean = true;
    private var _cachedWeekdays as Array<String>?;

    // Scene slot constants
    private const SLOT_MORNING = 0; // wakeTime .. wakeTime + 2.5h
    private const SLOT_DAILY   = 1; // daytime work
    private const SLOT_EAT     = 2; // 11:30 - 13:29, 18:00 - 19:29
    private const SLOT_EVENING = 3; // 19:30 - sleepTime
    private const SLOT_SLEEP   = 4; // sleepTime .. wakeTime or DND/Sleep Mode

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
    private const COLOR_TEMP        = 0xF0C264; // Amber (echoes right eye / medium stress)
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
    }

    function onLayout(dc as Dc) as Void {
        var h = dc.getHeight();
        initFonts(h);
        loadWeekdayCache();
        _aodCatBitmap = WatchUi.loadResource(Rez.Drawables.WatchAodCat) as BitmapResource;

        var ct = System.getClockTime();
        var ds = System.getDeviceSettings();
        _cachedSlot = getTimeSlot(ct.hour, ct.min, ds);
        ensureSceneBitmap(_cachedSlot);
    }

    function onShow() as Void {
        _lastDataMin = -1;
        _lastDataSec = -1;
        if (!_isSleeping) {
            _animOriginMs = System.getTimer();
            startAnimTimer();
        }
    }

    function onHide() as Void {
        stopAnimTimer();
    }

    function onEnterSleep() as Void {
        _isSleeping = true;
        stopAnimTimer();
        WatchUi.requestUpdate();
    }

    function onExitSleep() as Void {
        _isSleeping = false;
        _animOriginMs = System.getTimer();
        _lastClockSec = -1;
        _lastDataSec = -1;
        startAnimTimer();
        WatchUi.requestUpdate();
    }

    function onAnimTick() as Void {
        if (!_isSleeping) {
            WatchUi.requestUpdate();
        } else {
            stopAnimTimer();
        }
    }

    private function startAnimTimer() as Void {
        if (_isSleeping || _animRunning) {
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
            }
        }
        _animRunning = false;
    }

    private function initFonts(h as Number) as Void {
        _fontTime = Graphics.FONT_NUMBER_MILD;
        _fontSec = Graphics.FONT_XTINY;
        _fontDate = Graphics.FONT_XTINY;
        _fontStat = Graphics.FONT_XTINY;

        if (Graphics has :getVectorFont) {
            var timePx = (h * 0.168f).toNumber();
            var secPx = (h * 0.074f).toNumber();
            var datePx = (h * 0.060f).toNumber();
            var timeVec = Graphics.getVectorFont({
                :face => ["BionicBold", "RobotoCondensedBold", "RobotoMedium", "YantramanavRegular"],
                :size => timePx
            });
            if (timeVec != null) {
                _fontTime = timeVec;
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
        var curSec = clockTime.sec;
        var minChanged = (curMin != _lastDataMin);
        var secChanged = (curSec != _lastDataSec);

        if (!minChanged && !secChanged) {
            return;
        }

        var devSettings = System.getDeviceSettings();
        _cachedIs24Hour = devSettings.is24Hour;
        _cachedBurnIn = devSettings.requiresBurnInProtection;

        // Re-check sleep/DND scene every second so manual Sleep/DND toggle reacts promptly
        var newSlot = getTimeSlot(clockTime.hour, curMin, devSettings);
        var slotChanged = (newSlot != _cachedSlot);
        _cachedSlot = newSlot;
        var isSleepScene = (_cachedSlot == SLOT_SLEEP);

        if (minChanged) {
            _lastDataMin = curMin;
            var dateInfo = Gregorian.info(Time.now(), Time.FORMAT_SHORT);
            var weekdayStr = getWeekdayLabel(dateInfo.day_of_week as Number);
            _cachedDateStr = Lang.format("$1$ $2$/$3$", [
                weekdayStr,
                (dateInfo.month as Number).format("%02d"),
                (dateInfo.day as Number).format("%02d")
            ]);
            _cachedTempStr = getTemperatureString(devSettings.temperatureUnits);
            if (!isSleepScene) {
                _cachedStress = queryStressScore();
            } else {
                _cachedStress = null;
            }
        } else if (slotChanged && isSleepScene) {
            _cachedStress = null;
        } else if (slotChanged && !isSleepScene && _cachedStress == null) {
            _cachedStress = queryStressScore();
        }

        if (secChanged) {
            _lastDataSec = curSec;
            _cachedHrVal = getHeartRateValue();
            _cachedHrStr = (_cachedHrVal != null && (_cachedHrVal as Number) > 0)
                ? (_cachedHrVal as Number).format("%d")
                : "--";
            if (!isSleepScene) {
                var stepsInfo = getStepsInfo();
                _cachedSteps = stepsInfo[0];
                _cachedStepGoal = stepsInfo[1];
            }
        }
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

        var clockTime = System.getClockTime();
        refreshCachedData(clockTime);

        var hourStr = formatHour(clockTime.hour, _cachedIs24Hour);
        var minStr = clockTime.min.format("%02d");
        var sec = clockTime.sec;
        var secStr = sec.format("%02d");
        var isSleepScene = (_cachedSlot == SLOT_SLEEP);

        // AMOLED Burn-In Safe Always-On Display (AOD)
        if (_isSleeping && _cachedBurnIn) {
            stopAnimTimer();
            drawAod(dc, w, h, cx, cy, s, clockTime.min, hourStr + ":" + minStr, _cachedDateStr, _cachedTempStr, _cachedSteps, _cachedHrStr, _cachedStress, isSleepScene);
            return;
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

        // Dynamic theme aura color driven by Stress + Time of day / Garmin Sleep Mode
        ensureSceneBitmap(_cachedSlot);
        var moodColor = getMoodColor(_cachedStress, _cachedSlot);

        // Real-BPM cardiac lub-dub envelope [0.0 .. 1.0] for smooth 20 FPS halo & heart icon
        var beatAmp = computeHeartbeatAmp(tSec, _cachedHrVal);

        // 1. Static rock-steady catgirl background (shifted slightly down to give larger top clock generous breathing room)
        if (_bgBitmap != null) {
            var bmp = _bgBitmap as BitmapResource;
            var baseBgOffsetY = (8.0f * s).toNumber();
            dc.drawBitmap(cx - (bmp.getWidth() / 2), cy - (bmp.getHeight() / 2) + baseBgOffsetY, bmp);
        }

        // 2. Smooth 20 FPS Heartbeat + Stress concentric pulse halo framing catgirl
        drawHeartbeatHalo(dc, cx, cy + (10.0f * s).toNumber(), (w * 0.345f).toNumber(), s, beatAmp, _cachedHrVal, moodColor);

        // 3. Silky 20 FPS outer bezel Shooting-Star Second Comet
        drawSecondComet(dc, cx, cy, (w / 2) - (5.0f * s).toNumber(), s, smoothSec, moodColor);

        // 4. Smooth 20 FPS orbiting Gemini 4-point stars + Stress-reactive anime emote
        drawFloatingStarsAndMood(dc, w, h, s, tSec, _cachedStress, moodColor, isSleepScene);

        // 5. Top Row 1: Compact Weekday & Date strictly centered on vertical axis cx
        var dateY = (h * 0.088f).toNumber();
        drawTopDateRow(dc, cx, dateY, s, _cachedDateStr, tSec, moodColor);

        // 6. Top Row 2: Larger HH:MM strictly centered on cx (colon aligns with 12-o'clock & date!) + baseline-locked :SS
        var clockCenterY = (h * 0.187f).toNumber();
        drawTopClockWithSeconds(dc, cx, clockCenterY, s, hourStr, minStr, secStr, fracSec, moodColor);

        // 7. Bottom Curved Data Dock with dark obsidian capsules for 100% contrast over art
        var sideY = (h * 0.785f).toNumber();
        var leftX = (w * 0.268f).toNumber();
        var rightX = (w * 0.732f).toNumber();

        drawTempPill(dc, leftX, sideY, s, _cachedTempStr);
        drawHrPill(dc, rightX, sideY, s, _cachedHrStr, beatAmp);

        // 8. Center-bottom: Steps & Progress Arc (hidden during Sleep Mode)
        if (!isSleepScene) {
            var stepY = (h * 0.878f).toNumber();
            var stepStr = formatSteps(_cachedSteps);
            dc.setColor(COLOR_BG, Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx + 1, stepY + 1, _fontStat, stepStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            dc.setColor(COLOR_ACCENT_LT, Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx, stepY, _fontStat, stepStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

            drawBottomStepArc(dc, cx, cy, (w / 2) - (10.0f * s).toNumber(), s, _cachedSteps, _cachedStepGoal, moodColor);
        }
    }

    private function computeHeartbeatAmp(tSec as Float, hrVal as Number?) as Float {
        var bpm = (hrVal != null && (hrVal as Number) >= 40 && (hrVal as Number) <= 210)
            ? (hrVal as Number).toFloat()
            : 72.0f;
        var period = 60.0f / bpm;
        var cycles = tSec / period;
        var u = cycles - Math.floor(cycles).toFloat(); // [0.0 .. 1.0)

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
        // Silky 7-dot stardust tail trailing smoothly behind the gliding comet head
        for (var i = 7; i >= 1; i--) {
            var trailSec = smoothSec - (i.toFloat() * 0.16f);
            if (trailSec < 0.0f) {
                trailSec += 60.0f;
            }
            var pAng = ((trailSec * 6.0f) - 90.0f) * Math.PI.toFloat() / 180.0f;
            var px = cx + Math.round(radius.toFloat() * Math.cos(pAng).toFloat()).toNumber();
            var py = cy + Math.round(radius.toFloat() * Math.sin(pAng).toFloat()).toNumber();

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
        var ang = ((smoothSec * 6.0f) - 90.0f) * Math.PI.toFloat() / 180.0f;
        var sx = cx + Math.round(radius.toFloat() * Math.cos(ang).toFloat()).toNumber();
        var sy = cy + Math.round(radius.toFloat() * Math.sin(ang).toFloat()).toNumber();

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
        isSleepScene as Boolean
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

        // Stress-reactive cute anime mood emblem floating beside her upper-left cat ear
        var emoteX = (w * 0.195f).toNumber();
        var emoteY = (h * 0.355f).toNumber();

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
        var pts = [[x, y - topOff], [x - r, y + midOff], [x + r, y + midOff]];
        dc.fillPolygon(pts);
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
            var sweep = (span * ratio).toNumber();
            if (sweep < 2) {
                sweep = 2;
            }
            dc.setColor(accentColor, Graphics.COLOR_TRANSPARENT);
            dc.drawArc(cx, cy, radius, Graphics.ARC_COUNTER_CLOCKWISE, startDeg, startDeg + sweep);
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
        steps as Number,
        hrStr as String,
        stressVal as Number?,
        isSleepScene as Boolean
    ) as Void {
        // Gentle pixel-shift every minute to protect Venu 4 AMOLED panel
        var dx = ((minute % 5) - 2) * 3;
        var dy = (((minute / 5) % 5) - 2) * 3;

        // Clean matching vector clock in AOD
        dc.setColor(COLOR_AOD_TIME, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx + dx, (h * 0.155f).toNumber() + dy, _fontTime, timeStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        // Center crisp monoline vector catgirl (~6.7% lit pixels, shifts every minute)
        if (_aodCatBitmap != null) {
            var aodBmp = _aodCatBitmap as BitmapResource;
            dc.drawBitmap(cx - (aodBmp.getWidth() / 2) + dx, cy - (aodBmp.getHeight() / 2) + (4.0f * s).toNumber() + dy, aodBmp);
        }

        // Tiny stress-tinted sparkle dot beside cat ear in AOD (omitted in Sleep Mode)
        if (!isSleepScene && stressVal != null) {
            var aodMood = ((stressVal as Number) > 75) ? COLOR_HR : (((stressVal as Number) > 50) ? COLOR_TEMP : COLOR_ACCENT);
            drawTinyStar(dc, cx - (w * 0.19f).toNumber() + dx, (h * 0.355f).toNumber() + dy, Math.round(4.0f * s).toNumber(), aodMood);
        }

        dc.setColor(COLOR_AOD_SUB, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx + dx, (h * 0.790f).toNumber() + dy, _fontDate, dateStr + "  " + tempStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        if (isSleepScene) {
            dc.drawText(cx + dx, (h * 0.875f).toNumber() + dy, _fontDate, hrStr + " bpm", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        } else {
            var summary = Lang.format("$1$  |  $2$ bpm", [formatSteps(steps), hrStr]);
            dc.drawText(cx + dx, (h * 0.875f).toNumber() + dy, _fontDate, summary, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        }
    }

    private function drawTinyStar(dc as Dc, x as Number, y as Number, r as Number, color as Number) as Void {
        if (r < 2) {
            r = 2;
        }
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        var pts = [
            [x, y - r],
            [x + 1, y - 1],
            [x + r, y],
            [x + 1, y + 1],
            [x, y + r],
            [x - 1, y + 1],
            [x - r, y],
            [x - 1, y - 1]
        ];
        dc.fillPolygon(pts);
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
        var pts = [
            [x - wHalf, y - 1],
            [x + wHalf, y - 1],
            [x, y + tipY]
        ];
        dc.fillPolygon(pts);
    }

    private function getTimeSlot(hour as Number, minute as Number, devSettings as System.DeviceSettings) as Number {
        if ((devSettings has :doNotDisturb) && devSettings.doNotDisturb) {
            return SLOT_SLEEP;
        }

        var mins = hour * 60 + minute;

        var sleepStart = 1350; // fallback 22:30
        var wakeEnd = 360;     // fallback 06:00
        if (Toybox has :UserProfile) {
            var profile = UserProfile.getProfile();
            if (profile != null) {
                var st = profile.sleepTime;
                if (st != null) {
                    sleepStart = (st.value() / 60) % 1440;
                    if (sleepStart < 0) {
                        sleepStart += 1440;
                    }
                }
                var wt = profile.wakeTime;
                if (wt != null) {
                    wakeEnd = (wt.value() / 60) % 1440;
                    if (wakeEnd < 0) {
                        wakeEnd += 1440;
                    }
                }
            }
        }

        var inSleepWindow = false;
        if (sleepStart > wakeEnd) {
            inSleepWindow = (mins >= sleepStart || mins < wakeEnd);
        } else if (sleepStart < wakeEnd) {
            inSleepWindow = (mins >= sleepStart && mins < wakeEnd);
        }
        if (inSleepWindow) {
            return SLOT_SLEEP;
        }

        // Morning wake-up window: first 2.5 hours after configured wakeTime (wrap-safe across midnight)
        var sinceWake = (mins - wakeEnd + 1440) % 1440;
        if (sinceWake < 150) {
            return SLOT_MORNING;
        }

        if ((mins >= 690 && mins < 810) || (mins >= 1080 && mins < 1170)) {
            return SLOT_EAT;
        }

        // Evening relax window: 19:30 onward until bedtime (including after-midnight bedtimes like 00:00 / 00:30 / 01:00!)
        if (mins >= 1170 || (sleepStart < wakeEnd && mins < sleepStart)) {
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
        }
        _bgBitmap = WatchUi.loadResource(resId) as BitmapResource;
        _loadedSlot = slot;
    }

    private function getMoodColor(stressVal as Number?, slot as Number) as Number {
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
            var c = cond.temperature as Number;
            if (tempUnits == System.UNIT_STATUTE) {
                var f = ((c * 9.0f) / 5.0f + 32.0f + 0.5f).toNumber();
                return f.format("%d") + "°";
            }
            return c.format("%d") + "°";
        }
        return "--°";
    }

    private function getStepsInfo() as [Number, Number] {
        var info = ActivityMonitor.getInfo();
        var steps = 0;
        var goal = 8000;
        if (info != null) {
            if (info.steps != null) {
                steps = info.steps as Number;
            }
            if (info.stepGoal != null && (info.stepGoal as Number) > 0) {
                goal = info.stepGoal as Number;
            }
        }
        return [steps, goal];
    }

    private function formatSteps(steps as Number) as String {
        if (steps >= 1000) {
            var k = steps / 1000;
            var rem = steps % 1000;
            return Lang.format("$1$,$2$", [k.format("%d"), rem.format("%03d")]);
        }
        return steps.format("%d");
    }

    private function getHeartRateValue() as Number? {
        var actInfo = Activity.getActivityInfo();
        if (actInfo != null && actInfo.currentHeartRate != null) {
            return actInfo.currentHeartRate as Number;
        }
        var iter = ActivityMonitor.getHeartRateHistory(1, true);
        if (iter != null) {
            var sample = iter.next();
            if (sample != null && sample.heartRate != ActivityMonitor.INVALID_HR_SAMPLE) {
                return sample.heartRate as Number;
            }
        }
        return null;
    }

    private function queryStressScore() as Number? {
        if ((Toybox has :SensorHistory) && (Toybox.SensorHistory has :getStressHistory)) {
            var iter = SensorHistory.getStressHistory({ :period => 1, :order => SensorHistory.ORDER_NEWEST_FIRST });
            if (iter != null) {
                var sample = iter.next();
                if (sample != null && sample.data != null) {
                    return (sample.data as Numeric).toNumber();
                }
            }
        }
        var info = ActivityMonitor.getInfo();
        if (info != null && (info has :stressScore) && info.stressScore != null) {
            return info.stressScore as Number;
        }
        return null;
    }
}
