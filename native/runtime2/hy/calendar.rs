//! Native Hy authored calendar and CP932 text accounting, independent of host clocks.
//! Port of hy_script_calendar.gd and the qualified calendar operations in sr01_vm.gd.
#![forbid(unsafe_code)]

const MINUTE_MS: i64 = 60_000;
const DAYS: [u8; 13] = [0, 31, 29, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31];
const MONTH_START: [i64; 13] = [0, 0, 31, 60, 91, 121, 152, 182, 213, 244, 274, 305, 335];
const YEAR_DAYS: i64 = 366;
const WEEKDAY_MONTH_OFFSETS: [i64; 12] = [61, 92, 130, 161, 191, 222, 252, 283, 314, 334, 0, 30];
const YEAR_MINUTES: i64 = YEAR_DAYS * 1440;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Date {
    month: u8,
    day: u8,
    hour: u8,
    minute: u8,
}

impl Date {
    /// Invalid authored/saved states are outside this port's qualified domain.
    pub fn new(month: u8, day: u8, hour: u8, minute: u8) -> Option<Self> {
        if !(1..=12).contains(&month)
            || day == 0
            || day > DAYS[month as usize]
            || hour >= 24
            || minute >= 60
        {
            return None;
        }
        Some(Self {
            month,
            day,
            hour,
            minute,
        })
    }

    pub fn parts(self) -> (u8, u8, u8, u8) {
        (self.month, self.day, self.hour, self.minute)
    }

    /// Opcode 0x71: the predecessor's authored month-offset weekday.
    pub fn weekday(self) -> i64 {
        (WEEKDAY_MONTH_OFFSETS[usize::from(self.month) - 1] + i64::from(self.day) + 1) % 7
    }

    fn day_index(self) -> i64 {
        MONTH_START[self.month as usize] + i64::from(self.day) - 1
    }

    fn day_from_index(&mut self, index: i64) {
        for month in (1..=12).rev() {
            if index >= MONTH_START[month] {
                self.month = month as u8;
                self.day = (index - MONTH_START[month] + 1) as u8;
                return;
            }
        }
        unreachable!("only normalized year days admitted");
    }

    /// 4052F8: authored year orders November through October.
    pub fn cycle_minute(self) -> i64 {
        (self.day_index() - MONTH_START[11]).rem_euclid(YEAR_DAYS) * 1440
            + i64::from(self.hour) * 60
            + i64::from(self.minute)
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Calendar {
    date: Date,
    remainder_ms: u16,
    limit: Option<Date>,
}

impl Calendar {
    /// The legacy zero/no-valid-limit sentinel is represented as None.
    pub fn new(date: Date, remainder_ms: u16, limit: Option<Date>) -> Option<Self> {
        (i64::from(remainder_ms) < MINUTE_MS).then_some(Self {
            date,
            remainder_ms,
            limit,
        })
    }

    pub fn snapshot(&self) -> (Date, u16, Option<Date>) {
        (self.date, self.remainder_ms, self.limit)
    }

    fn allowed(&self) -> bool {
        self.limit
            .is_none_or(|limit| self.date.cycle_minute() <= limit.cycle_minute())
    }

    fn clamp(&mut self) {
        if !self.allowed() {
            self.date = self.limit.expect("checked limit");
            self.remainder_ms = 0;
        }
    }

    fn fold_days(&mut self, days: i64) {
        let index = (self.date.day_index() + days.rem_euclid(YEAR_DAYS)).rem_euclid(YEAR_DAYS);
        self.date.day_from_index(index);
    }

    /// Opcode 0x81: relative days, including limit clamp.
    pub fn add_days(&mut self, days: i64) {
        if self.allowed() {
            self.fold_days(days);
            self.clamp();
        }
    }

    /// Opcode 0x82: fold signed minutes, then clamp the resulting date.
    pub fn add_minutes(&mut self, minutes: i64) {
        if minutes == 0 || !self.allowed() {
            return;
        }
        // Split before addition (including i64 endpoints).
        let total =
            i64::from(self.date.hour) * 60 + i64::from(self.date.minute) + minutes.rem_euclid(1440);
        let carry = minutes.div_euclid(1440) + total.div_euclid(1440);
        let within_day = total.rem_euclid(1440);
        self.date.hour = (within_day / 60) as u8;
        self.date.minute = (within_day % 60) as u8;
        self.fold_days(carry);
        self.clamp();
    }

    /// 405708: native signed 32-bit addition, then normalize fractional minutes.
    /// Unlike a relative-minute opcode, the first forbidden minute in the
    /// authored direction triggers the cap, even if the folded end is allowed.
    pub fn add_script_time(&mut self, ms: i64) {
        if ms == 0 || !self.allowed() {
            return;
        }
        let total = i64::from((ms as u32).wrapping_add(u32::from(self.remainder_ms)) as i32);
        let remainder = total.rem_euclid(MINUTE_MS);
        let minutes = total.div_euclid(MINUTE_MS);
        if let Some(limit) = self.limit {
            let current = self.date.cycle_minute();
            let ceiling = limit.cycle_minute();
            if minutes != 0
                && ceiling < YEAR_MINUTES - 1
                && (minutes > ceiling - current || minutes < -current)
            {
                self.date = limit;
                self.remainder_ms = 0;
                return;
            }
        }
        self.remainder_ms = remainder as u16;
        self.add_minutes(minutes);
    }

    /// 0x72 / 405524/405638: independent valid time components; clear fraction.
    pub fn set_time(&mut self, hour: i64, minute: i64) {
        if (0..24).contains(&hour) {
            self.date.hour = hour as u8;
        }
        if (0..60).contains(&minute) {
            self.date.minute = minute as u8;
        }
        self.remainder_ms = 0;
    }

    /// 0x6D: preserve fraction; refuse invalid dates outside the qualified domain.
    pub fn set_date(&mut self, month: u8, day: u8) -> bool {
        let Some(date) = Date::new(month, day, self.date.hour, self.date.minute) else {
            return false;
        };
        self.date = date;
        true
    }
}

fn lead(b: u8) -> bool {
    matches!(b, 0x81..=0x9f | 0xe0..=0xfc)
}

/// Count original authored CP932 units, not translated display characters.
/// Unsupported live %-substitutions retain the existing zero-unit behavior.
pub fn text_units(raw: &[u8]) -> u16 {
    let (mut used, mut segment, mut total) = (0u16, 0u16, 0u16);
    let (mut instant, mut pending_backslash) = (false, false);
    let mut i = 0;
    while i < raw.len() {
        let b = raw[i];
        if b == 0 {
            break;
        }
        if lead(b) && i + 1 < raw.len() {
            if used >= 254 {
                break;
            }
            if segment == 0 {
                instant = b == 0x81 && raw[i + 1] == 0x79;
            }
            used += 2;
            segment += 2;
            pending_backslash = false;
            i += 2;
            continue;
        }
        if matches!(b, 0x20 | 9 | 10 | 13) {
            i += 1;
            continue;
        }
        if b == b'%' {
            if raw
                .get(i + 1)
                .is_some_and(|marker| matches!(*marker, b'r' | b'v' | b's'))
            {
                return 0;
            }
            i += 1;
            continue;
        }
        if used >= 255 {
            break;
        }
        used += 1;
        if pending_backslash && matches!(b, b'n' | b'p') {
            if !instant {
                total += (segment - 1) >> 1;
            }
            segment = 0;
            instant = false;
            pending_backslash = false;
        } else {
            segment += 1;
            pending_backslash = b == b'\\';
        }
        i += 1;
    }
    if instant {
        total
    } else {
        total + (segment >> 1)
    }
}

/// Timing of a selected authored string. VM still owns the valid string index
/// and the commit-once barrier; this function does not charge or mutate state.
pub fn text_time_ms(units: u16, text_speed: i64) -> i64 {
    if text_speed <= 0 {
        0
    } else {
        i64::from(units) * (30_000 / text_speed)
    }
}
