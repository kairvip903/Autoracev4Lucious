-- KAITUN V4 CONFIG
-- VI: Dán trước loadstring · nút bật/tắt chỉnh trong GUI (tab Cài đặt)
-- EN: Paste before loadstring · on/off toggles are in the GUI (Settings tab)

getgenv().LH_Key = ""                    -- Key (trống = hiện ô nhập key) / Key (empty = show key box)

getgenv().KaitunV4 = {
    -- Acc chính / phụ · Main / Support
    Main = {"TenAccChinh"},              -- Tên acc chính (Username) / Main account username(s)
    Support = {"AccPhu1", "AccPhu2"},    -- Acc phụ ở máy khác (cùng máy tự nhận) / Supports on other devices (same device = auto)
    FollowMain = true,                   -- Acc phụ vào server acc chính / Supports join main's server

    -- PvP sau Trial · PvP after Trial
    MainHide = true,                     -- Acc chính trốn trần khi có người lạ / Main hides on ceiling vs outsiders
    ResetDelay = 3,                      -- Acc phụ chờ (giây) rồi tự chết nhường / Seconds before supports reset for main
    PvP = {},                            -- Chỉnh bộ đánh, vd {HitboxSize = 18} / Fight engine tweaks

    -- Đổi tộc · Race change
    AutoRace = true,                     -- Acc chính đủ 5/5 Gear đổi tộc, acc phụ trùng tộc thì đổi / Main 5/5 Gear → new race, duplicate support → reroll
    RaceBuyRetryHours = 6,               -- Mua Ghoul/Cyborg lỗi thì bỏ qua (giờ) / Skip Ghoul/Cyborg after a failed buy (hours)
    MaxRerollPerHour = 20,               -- Số lần quay tộc tối đa / giờ / Max rerolls per hour

    -- Raid lấy Fragments · Raid for Fragments
    AutoRaid = true,                     -- Thiếu Fragments thì đi raid / Raid when Fragments are short
    Raid = "Flame",                      -- Chip raid (beli, thiếu thì lấy trái < 1M) / Raid chip (beli, else a fruit < 1M)

    -- Khác · Other
    Team = "Pirates",                    -- "Pirates" hoặc / or "Marines"
    TweenSpeed = 300,                    -- Tốc độ bay / Fly speed
    FPS = 60,                            -- Giới hạn FPS khi bật Tăng FPS / FPS cap with Boost FPS
}

loadstring(game:HttpGet("https://raw.githubusercontent.com/kairvip903/Autoracev4Lucious/main/KaitunRaceV4"))()
