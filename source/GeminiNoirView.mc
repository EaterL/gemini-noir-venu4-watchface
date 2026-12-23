import Toybox.Activity;
import Toybox.ActivityMonitor;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;
import Toybox.SensorHistory;
import Toybox.System;
import Toybox.Time;
import Toybox.Time.Gregorian;
import Toybox.UserProfile;
import Toybox.WatchUi;
import Toybox.Weather;

class GeminiNoirView extends WatchUi.WatchFace {

    private var _bgBitmap as BitmapResource?;
    private var _aodCatBitmap as BitmapResource?;
    private var _loadedSlot as Number = -1;
    private var _isSleeping as Boolean = false;

    // Scene slot constants
    private const SLOT_MORNING = 0; // 06:00 - 09:29
    private const SLOT_DAILY   = 1; // 09:30 - 11:29, 13:30 - 17:59
    private const SLOT_EAT     = 2; // 11:30 - 13:29, 18:00 - 19:29
    private const SLOT_EVENING = 3; // 19:30 - 22:29
    private const SLOT_SLEEP   = 4; // 22:30 - 05:59

    // Cache stress lookup once per minute to respect watchface power budget
    private var _cachedStress as Number? = null;
    private var _lastStressMin as Number = -1;

    // Gemini Noir palette
    private const COLOR_BG        = 0x000000;
    private const COLOR_FG        = 0xECECF0;
    private const COLOR_ACCENT    = 0x9B8CFF;
    private const COLOR_ACCENT_LT = 0xC4BBFF;
    private const COLOR_ARC_TRACK = 0x262436;
    private const COLOR_REST      = 0x7FD6A8; // Calm mint-sage (low stress)
    private const COLOR_TEMP      = 0xF0C264; // Amber (echoes right eye / medium stress)
    private const COLOR_HR        = 0xF2798F; // Ruby  (echoes left eye / high HR / high stress)
    private const COLOR_SWEAT     = 0x7CC4FA; // Cute anime sweatdrop blue
    private const COLOR_AOD_TIME  = 0xB8B4D4;
    private const COLOR_AOD_SUB   = 0x7A7696;

    function initialize() {
        WatchFace.initialize();
    }

    function onLayout(dc as Dc) as Void {
        _aodCatBitmap = WatchUi.loadResource(Rez.Drawables.WatchAodCat) as BitmapResource;
        var ct = System.getClockTime();
        var ds = System.getDeviceSettings();
        ensureSceneBitmap(getTimeSlot(ct.hour, ct.min, ds));
    }

    function onShow() as Void {
    }

    function onHide() as Void {
    }

    function onEnterSleep() as Void {
        _isSleeping = true;
        WatchUi.requestUpdate();
    }

    function onExitSleep() as Void {
        _isSleeping = false;
        WatchUi.requestUpdate();
    }

    function onUpdate(dc as Dc) as Void {
        var w = dc.getWidth();
        var h = dc.getHeight();
        var cx = w / 2;
        var cy = h / 2;

        if (dc has :setAntiAlias) {
            dc.setAntiAlias(true);
        }

        dc.setColor(COLOR_BG, COLOR_BG);
        dc.clear();

        var clockTime = System.getClockTime();
        var devSettings = System.getDeviceSettings();
        var now = Time.now();
        var dateInfo = Gregorian.info(now, Time.FORMAT_SHORT);

        var hourStr = formatHour(clockTime.hour, devSettings.is24Hour);
        var minStr = clockTime.min.format("%02d");
        var sec = clockTime.sec;
        var secStr = sec.format("%02d");

        var weekdayStr = getWeekdayLabel(dateInfo.day_of_week as Number);
        var dateStr = Lang.format("$1$ $2$/$3$", [
            weekdayStr,
            (dateInfo.month as Number).format("%02d"),
            (dateInfo.day as Number).format("%02d")
        ]);

        var tempStr = getTemperatureString(devSettings.temperatureUnits);
        var hrVal = getHeartRateValue();
        var hrStr = (hrVal != null && hrVal > 0) ? hrVal.format("%d") : "--";

        // Determine time slot / Sleep Mode BEFORE querying steps or stress to save battery during sleep
        var slot = getTimeSlot(clockTime.hour, clockTime.min, devSettings);
        var isSleepScene = (slot == SLOT_SLEEP);

        var steps = 0;
        var stepGoal = 8000;
        var stressVal = null as Number?;
        if (!isSleepScene) {
            var stepsInfo = getStepsInfo();
            steps = stepsInfo[0];
            stepGoal = stepsInfo[1];
            stressVal = getStressScoreCached(clockTime.min);
        }

        // AMOLED Burn-In Safe Always-On Display (AOD)
        if (_isSleeping && devSettings.requiresBurnInProtection) {
            drawAod(dc, w, h, cx, cy, clockTime.min, hourStr + ":" + minStr, dateStr, tempStr, steps, hrStr, stressVal, isSleepScene);
            return;
        }

        // Dynamic theme aura color driven by Stress + Time of day / Garmin Sleep Mode
        ensureSceneBitmap(slot);
        var moodColor = getMoodColor(stressVal, slot);

        // Subtle catgirl breathing motion driven by Time (1Hz), Sleep calm, & Stress pace
        var breathPeriod = (slot == SLOT_SLEEP) ? 6.0 : ((stressVal != null && stressVal > 75) ? 2.0 : 4.0);
        var phase = (sec.toFloat() / breathPeriod) * 2.0 * Math.PI;
        var catBobY = (Math.sin(phase) * ((slot == SLOT_SLEEP) ? 1.8 : 2.5)).toNumber();

        // 1. Catgirl background with subtle live breathing float
        if (_bgBitmap != null) {
            var bmp = _bgBitmap as BitmapResource;
            dc.drawBitmap(cx - (bmp.getWidth() / 2), cy - (bmp.getHeight() / 2) + catBobY, bmp);
        }

        // 2. Live Heartbeat + Stress concentric pulse halo behind/around catgirl
        drawHeartbeatHalo(dc, cx, cy + 4 + catBobY, (w * 0.34).toNumber(), sec, hrVal, moodColor);

        // 3. Outer circular bezel gliding Second Comet (easy peripheral check for clocking in!)
        drawSecondComet(dc, cx, cy, (w / 2) - 5, sec, moodColor);

        // 4. Floating animated 4-point Gemini stars + Stress-reactive anime emote by cat ear
        drawFloatingStarsAndMood(dc, cx, cy, w, h, sec, catBobY, stressVal, moodColor);

        // 5. Top-center Clock with crisp live SECONDS (:SS) for work check-in!
        drawTopClockWithSeconds(dc, cx, (h * 0.052).toNumber(), hourStr, minStr, secStr, sec, moodColor);

        // 6. Weekday & Date right beneath clock
        var dateY = (h * 0.218).toNumber();
        dc.setColor(COLOR_ACCENT_LT, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, dateY, Graphics.FONT_XTINY, dateStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        var starPulse = (sec % 2 == 0) ? 5 : 3;
        drawTinyStar(dc, cx - (w * 0.22).toNumber(), dateY, starPulse, moodColor);
        drawTinyStar(dc, cx + (w * 0.22).toNumber(), dateY, (sec % 2 == 0) ? 3 : 5, moodColor);

        // 7. Bottom curved data bar: Temperature (left), Steps (center), Heart Rate (right)
        var sideY = (h * 0.785).toNumber();
        var leftX = (w * 0.275).toNumber();
        var rightX = (w * 0.725).toNumber();

        // Left: Temperature
        drawThermometerIcon(dc, leftX - 24, sideY, COLOR_TEMP);
        dc.setColor(COLOR_FG, Graphics.COLOR_TRANSPARENT);
        dc.drawText(leftX - 8, sideY, Graphics.FONT_TINY, tempStr, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);

        // Right: Pulsing Heart Rate (icon expands in rhythm with HR)
        var hrBeat = (hrVal != null && hrVal > 105) ? true : (sec % 2 == 0);
        drawHeartIcon(dc, rightX - 22, sideY, COLOR_HR, hrBeat);
        dc.setColor(COLOR_FG, Graphics.COLOR_TRANSPARENT);
        dc.drawText(rightX - 5, sideY, Graphics.FONT_TINY, hrStr, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);

        // Center-bottom: Steps & Progress Arc (hidden during Sleep Mode to save power & keep nighttime calm)
        if (!isSleepScene) {
            var stepY = (h * 0.865).toNumber();
            dc.setColor(COLOR_ACCENT_LT, Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx, stepY, Graphics.FONT_TINY, formatSteps(steps), Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

            drawBottomStepArc(dc, cx, cy, (w / 2) - 10, steps, stepGoal, moodColor);
        }
    }

    private function drawTopClockWithSeconds(
        dc as Dc,
        cx as Number,
        y as Number,
        hourStr as String,
        minStr as String,
        secStr as String,
        sec as Number,
        accentColor as Number
    ) as Void {
        var fontMain = Graphics.FONT_NUMBER_HOT;
        var fontSec = Graphics.FONT_SMALL;

        // Shift HH:MM slightly left (-16px) so HH:MM + :SS stays optically centered!
        var mainCx = cx - 16;
        var colonW = dc.getTextWidthInPixels(":", fontMain);
        var minW = dc.getTextWidthInPixels(minStr, fontMain);
        var halfColon = colonW / 2;

        // Subtle dark shadow for crisp readability
        dc.setColor(COLOR_BG, Graphics.COLOR_TRANSPARENT);
        dc.drawText(mainCx - halfColon - 1, y + 2, fontMain, hourStr, Graphics.TEXT_JUSTIFY_RIGHT);
        dc.drawText(mainCx + 1, y + 2, fontMain, ":", Graphics.TEXT_JUSTIFY_CENTER);
        dc.drawText(mainCx + halfColon + 3, y + 2, fontMain, minStr, Graphics.TEXT_JUSTIFY_LEFT);

        // Crisp HH:MM digits + pulsing starlight colon
        dc.setColor(COLOR_FG, Graphics.COLOR_TRANSPARENT);
        dc.drawText(mainCx - halfColon - 2, y, fontMain, hourStr, Graphics.TEXT_JUSTIFY_RIGHT);
        dc.setColor((sec % 2 == 0) ? accentColor : COLOR_ACCENT_LT, Graphics.COLOR_TRANSPARENT);
        dc.drawText(mainCx, y - 2, fontMain, ":", Graphics.TEXT_JUSTIFY_CENTER);
        dc.setColor(COLOR_FG, Graphics.COLOR_TRANSPARENT);
        dc.drawText(mainCx + halfColon + 2, y, fontMain, minStr, Graphics.TEXT_JUSTIFY_LEFT);

        // Live Seconds (:SS) tucked neatly beside minutes for instant work check-in!
        var secX = mainCx + halfColon + minW + 6;
        var secY = y + 22;
        dc.setColor(COLOR_BG, Graphics.COLOR_TRANSPARENT);
        dc.drawText(secX + 1, secY + 1, fontSec, secStr, Graphics.TEXT_JUSTIFY_LEFT);
        dc.setColor(COLOR_ACCENT_LT, Graphics.COLOR_TRANSPARENT);
        dc.drawText(secX, secY, fontSec, secStr, Graphics.TEXT_JUSTIFY_LEFT);
    }

    private function drawSecondComet(dc as Dc, cx as Number, cy as Number, radius as Number, sec as Number, accentColor as Number) as Void {
        // Trailing 2 faint stardust dots behind current second position
        for (var i = 2; i >= 1; i--) {
            var prevSec = (sec - i + 60) % 60;
            var pAng = ((prevSec * 6.0) - 90.0) * Math.PI / 180.0;
            var px = cx + (radius * Math.cos(pAng)).toNumber();
            var py = cy + (radius * Math.sin(pAng)).toNumber();
            dc.setColor((i == 1) ? accentColor : COLOR_ARC_TRACK, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(px, py, (i == 1) ? 2 : 1);
        }
        // Bright current second star dot
        var ang = ((sec * 6.0) - 90.0) * Math.PI / 180.0;
        var sx = cx + (radius * Math.cos(ang)).toNumber();
        var sy = cy + (radius * Math.sin(ang)).toNumber();
        dc.setColor(COLOR_FG, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(sx, sy, 3);
    }

    private function drawHeartbeatHalo(dc as Dc, cx as Number, cy as Number, baseR as Number, sec as Number, hrVal as Number?, moodColor as Number) as Void {
        var isElevated = (hrVal != null && hrVal >= 105);
        var haloColor = isElevated ? COLOR_HR : moodColor;
        var pulseExpand = (sec % 2 == 0) ? 5 : 0;

        dc.setPenWidth(isElevated ? 2 : 1);
        dc.setColor(haloColor, Graphics.COLOR_TRANSPARENT);
        // Subtle twin side arcs framing her silhouette without crossing clock or bottom dock
        dc.drawArc(cx, cy, baseR + pulseExpand, Graphics.ARC_COUNTER_CLOCKWISE, 152, 208);
        dc.drawArc(cx, cy, baseR + pulseExpand, Graphics.ARC_COUNTER_CLOCKWISE, 332, 28);
        dc.setPenWidth(1);
    }

    private function drawFloatingStarsAndMood(
        dc as Dc,
        cx as Number,
        cy as Number,
        w as Number,
        h as Number,
        sec as Number,
        catBobY as Number,
        stressVal as Number?,
        moodColor as Number
    ) as Void {
        // Left & right animated orbiting Gemini 4-point stars
        var sBobA = ((sec % 4) - 2) * 2;
        var sBobB = (((sec + 2) % 4) - 2) * 2;
        var rA = (sec % 2 == 0) ? 7 : 5;
        var rB = (sec % 2 == 0) ? 5 : 7;

        drawTinyStar(dc, (w * 0.17).toNumber(), (h * 0.56).toNumber() + sBobA, rA, COLOR_ACCENT_LT);
        drawTinyStar(dc, (w * 0.83).toNumber(), (h * 0.44).toNumber() + sBobB, rB, moodColor);

        // Stress-reactive cute anime mood emblem floating beside her upper-left cat ear!
        var emoteX = (w * 0.24).toNumber();
        var emoteY = (h * 0.34).toNumber() + catBobY;

        if (stressVal != null && stressVal > 75) {
            // High stress (>75): Cute pulsing anime anger/alert mark (💢) in ruby
            var sz = (sec % 2 == 0) ? 7 : 5;
            drawAngerMark(dc, emoteX, emoteY, sz, COLOR_HR);
        } else if (stressVal != null && stressVal > 50) {
            // Medium stress (51-75): Cute floating anime sweatdrop (💧)
            var dropY = emoteY + ((sec % 2 == 0) ? 2 : -1);
            drawSweatDrop(dc, emoteX, dropY, COLOR_SWEAT);
        } else if (stressVal != null && stressVal <= 25) {
            // Relaxed (0-25): Calm twin healing sparkles in mint-lavender
            drawTinyStar(dc, emoteX, emoteY, (sec % 2 == 0) ? 6 : 4, COLOR_REST);
            drawTinyStar(dc, emoteX - 11, emoteY + 10, 3, COLOR_ACCENT_LT);
        }
    }

    private function drawSweatDrop(dc as Dc, x as Number, y as Number, color as Number) as Void {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(x, y + 4, 5);
        var pts = [[x, y - 6], [x - 5, y + 3], [x + 5, y + 3]];
        dc.fillPolygon(pts);
        dc.setColor(COLOR_FG, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(x - 2, y + 3, 1);
    }

    private function drawAngerMark(dc as Dc, x as Number, y as Number, r as Number, color as Number) as Void {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(2);
        // 4 little curved-look corner ticks forming classic anime 💢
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

    private function drawBottomStepArc(dc as Dc, cx as Number, cy as Number, radius as Number, steps as Number, goal as Number, accentColor as Number) as Void {
        var startDeg = 228;
        var endDeg = 312;
        var span = endDeg - startDeg;

        dc.setPenWidth(5);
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

        dc.setColor(COLOR_AOD_TIME, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx + dx, (h * 0.16).toNumber() + dy, Graphics.FONT_NUMBER_MEDIUM, timeStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        // Center crisp monoline vector catgirl (~6.7% lit pixels, shifts every minute)
        if (_aodCatBitmap != null) {
            var aodBmp = _aodCatBitmap as BitmapResource;
            dc.drawBitmap(cx - (aodBmp.getWidth() / 2) + dx, cy - (aodBmp.getHeight() / 2) + dy, aodBmp);
        }

        // Tiny stress-tinted sparkle dot beside cat ear in AOD (omitted in Sleep Mode)
        if (!isSleepScene && stressVal != null) {
            var aodMood = (stressVal > 75) ? COLOR_HR : ((stressVal > 50) ? COLOR_TEMP : COLOR_ACCENT);
            drawTinyStar(dc, cx - (w * 0.185).toNumber() + dx, (h * 0.345).toNumber() + dy, 4, aodMood);
        }

        dc.setColor(COLOR_AOD_SUB, Graphics.COLOR_TRANSPARENT);
        if (isSleepScene) {
            // Ultra-minimal Sleep AOD: weekday/date + temp + resting HR (no steps/stress to save battery!)
            dc.drawText(cx + dx, (h * 0.80).toNumber() + dy, Graphics.FONT_XTINY, dateStr + "  " + tempStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            dc.drawText(cx + dx, (h * 0.867).toNumber() + dy, Graphics.FONT_XTINY, hrStr + " bpm", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        } else {
            dc.drawText(cx + dx, (h * 0.80).toNumber() + dy, Graphics.FONT_XTINY, dateStr + "  " + tempStr, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            var summary = Lang.format("$1$  |  $2$ bpm", [formatSteps(steps), hrStr]);
            dc.drawText(cx + dx, (h * 0.867).toNumber() + dy, Graphics.FONT_XTINY, summary, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        }
    }

    private function drawTinyStar(dc as Dc, x as Number, y as Number, r as Number, color as Number) as Void {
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

    private function drawThermometerIcon(dc as Dc, x as Number, y as Number, color as Number) as Void {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(2);
        dc.drawRoundedRectangle(x - 3, y - 10, 6, 13, 3);
        dc.fillCircle(x, y + 5, 4);
        dc.drawLine(x, y - 4, x, y + 4);
        dc.setPenWidth(1);
    }

    private function drawHeartIcon(dc as Dc, x as Number, y as Number, color as Number, expanded as Boolean) as Void {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        var r = expanded ? 4 : 3;
        var wHalf = expanded ? 7 : 6;
        var tipY = expanded ? 8 : 6;
        dc.fillCircle(x - 3, y - 2, r);
        dc.fillCircle(x + 3, y - 2, r);
        var pts = [
            [x - wHalf, y - 1],
            [x + wHalf, y - 1],
            [x, y + tipY]
        ];
        dc.fillPolygon(pts);
    }

    private function getTimeSlot(hour as Number, minute as Number, devSettings as System.DeviceSettings) as Number {
        // 1. If Garmin Sleep Mode / Do Not Disturb is active, immediately show Sleeping Catgirl!
        if ((devSettings has :doNotDisturb) && devSettings.doNotDisturb) {
            return SLOT_SLEEP;
        }

        var mins = hour * 60 + minute;

        // 2. Sync automatically with the watch's configured Sleep & Wake schedule from UserProfile
        var sleepStart = 1350; // fallback 22:30
        var wakeEnd = 360;     // fallback 06:00
        if (Toybox has :UserProfile) {
            var profile = UserProfile.getProfile();
            if (profile != null) {
                var st = profile.sleepTime;
                if (st != null) {
                    sleepStart = (st.value() / 60) % 1440;
                }
                var wt = profile.wakeTime;
                if (wt != null) {
                    wakeEnd = (wt.value() / 60) % 1440;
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

        // Morning wake-up window: first 2.5 hours after your configured wakeTime (or 06:00-09:29)
        var morningEnd = (wakeEnd + 150) % 1440;
        if (wakeEnd < morningEnd && mins >= wakeEnd && mins < morningEnd) {
            return SLOT_MORNING;
        }

        if ((mins >= 690 && mins < 810) || (mins >= 1080 && mins < 1170)) {
            return SLOT_EAT;     // 11:30 - 13:29 & 18:00 - 19:29
        } else if (mins >= 1170 && mins < sleepStart) {
            return SLOT_EVENING; // 19:30 - bedtime
        }
        return SLOT_DAILY;
    }

    private function ensureSceneBitmap(slot as Number) as Void {
        if (slot == _loadedSlot && _bgBitmap != null) {
            return;
        }
        // Release previous scene first so only 1 background bitmap stays in RAM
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
            if (stressVal > 75) {
                return COLOR_HR;     // Ruby alert
            } else if (stressVal > 50) {
                return COLOR_TEMP;   // Warm amber tension
            } else if (stressVal <= 25) {
                return COLOR_REST;   // Calm mint-sage
            }
        }
        if (slot == SLOT_MORNING || slot == SLOT_EAT) {
            return COLOR_TEMP;       // Warm sunrise / mealtime amber
        } else if (slot == SLOT_EVENING) {
            return 0xC084FC;         // Evening lavender-pink
        } else if (slot == SLOT_SLEEP) {
            return 0x8177E8;         // Calm midnight indigo
        }
        return COLOR_ACCENT;         // Classic starlight periwinkle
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
        var ids = [
            Rez.Strings.Sun,
            Rez.Strings.Mon,
            Rez.Strings.Tue,
            Rez.Strings.Wed,
            Rez.Strings.Thu,
            Rez.Strings.Fri,
            Rez.Strings.Sat
        ];
        var idx = dow - 1;
        if (idx < 0 || idx >= ids.size()) {
            idx = 0;
        }
        return WatchUi.loadResource(ids[idx]) as String;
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

    private function getStressScoreCached(currentMin as Number) as Number? {
        if (currentMin == _lastStressMin) {
            return _cachedStress;
        }
        _lastStressMin = currentMin;
        _cachedStress = null;

        if ((Toybox has :SensorHistory) && (Toybox.SensorHistory has :getStressHistory)) {
            var iter = SensorHistory.getStressHistory({ :period => 1, :order => SensorHistory.ORDER_NEWEST_FIRST });
            if (iter != null) {
                var sample = iter.next();
                if (sample != null && sample.data != null) {
                    _cachedStress = (sample.data as Numeric).toNumber();
                    return _cachedStress;
                }
            }
        }
        var info = ActivityMonitor.getInfo();
        if (info != null && (info has :stressScore) && info.stressScore != null) {
            _cachedStress = info.stressScore as Number;
        }
        return _cachedStress;
    }
}
