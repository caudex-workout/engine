//! Half-open windows in UTC Unix seconds, independent of local calendar conventions.
pub const Window = struct {
    start: i64,
    end: i64,

    pub fn valid(self: Window) bool {
        return self.start < self.end;
    }

    pub fn contains(self: Window, seconds: i64) bool {
        return self.start <= seconds and seconds < self.end;
    }

    pub fn duration(self: Window) u64 {
        return if (self.valid()) @intCast(@as(i128, self.end) - self.start) else 0;
    }
};

pub const Page = struct {
    offset: u32 = 0,
    limit: u16 = 256,

    pub fn valid(self: Page) bool {
        return self.limit > 0 and self.limit <= 256;
    }
};
