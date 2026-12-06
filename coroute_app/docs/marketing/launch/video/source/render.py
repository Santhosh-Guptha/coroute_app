"""CoRoute promo renderer. Streams frames to ffmpeg (low RAM).
usage: python render.py <reel30|reel15|square20|cover> <out_path> [--frames t1,t2,...]
"""
import sys, math, os
import numpy as np, cv2
from PIL import Image, ImageDraw, ImageFont, ImageFilter

from pathlib import Path
REPO = str(Path(__file__).resolve().parents[5]).replace("\\", "/") + "/"  # coroute_app/
SCR = REPO + "docs/website_preview_v362/assets/screens/"
FONT = REPO + "assets/fonts/Manrope-Variable.ttf"
ICON = REPO + "assets/branding/coroute_icon.png"
FPS = 30

TEAL_D = (15, 79, 87); TEAL_L = (47, 143, 152); AMBER = (240, 166, 64)
DEEP = (8, 46, 52); WHITE = (255, 255, 255)

def font(size, weight=800):
    f = ImageFont.truetype(FONT, size)
    f.set_variation_by_axes([weight])
    return f

# ---------------- easing ----------------
def clamp(x, a=0.0, b=1.0): return max(a, min(b, x))
def eo(x): x = clamp(x); return 1 - (1 - x) ** 3
def ei(x): x = clamp(x); return x ** 3
def eio(x): x = clamp(x); return 4 * x ** 3 if x < .5 else 1 - (-2 * x + 2) ** 3 / 2
def eback(x):
    x = clamp(x); c1 = 1.70158; c3 = c1 + 1
    return 1 + c3 * (x - 1) ** 3 + c1 * (x - 1) ** 2

# ---------------- beats ----------------
# screens: list of (name, focus_x, focus_y, zoom_start, zoom_end)
BEATS = {
    "group": dict(kicker="LIVE GROUP MAP", head="Whole pack. *One* *screen.*",
                  sub="Live group map with lead and sweeper",
                  screens=[("ride", .5, .42, 1.0, 1.10)]),
    "sos": dict(kicker="SOS", head="Hold *3 s.* Your group knows.",
                sub="No data? SOS goes by SMS from your own SIM",
                screens=[("hold", .5, .30, 1.0, 1.06), ("sos", .5, .32, 1.04, 1.10)]),
    "crash": dict(kicker="CRASH DETECTION", head="Took a fall? *It* *asks* *first.*",
                  sub="30 s countdown, then your group and contacts are alerted",
                  screens=[("crash", .5, .34, 1.0, 1.10)]),
    "intercom": dict(kicker="RIDE INTERCOM", head="Talk to the *whole* *pack.*",
                     sub="Push-to-talk helmet intercom on the ride",
                     screens=[("ride", .62, .86, 1.45, 1.70)]),
    "plan": dict(kicker="TRIP PLANNING", head="Plan it. *RSVP.* Ride.",
                 sub="Trips with stops, RSVP and a pack checklist",
                 screens=[("plan", .5, .40, 1.0, 1.06), ("intercom", .45, .30, 1.10, 1.18)]),
    "club": dict(kicker="CLUBS & CREWS", head="Find your *club* & *crew.*",
                 sub="Clubs, crews and riding friends",
                 screens=[("club", .5, .32, 1.0, 1.10)]),
    "offline": dict(kicker="OFFLINE", head="Out of network? *Stay* *linked.*",
                    sub="Save maps on Wi-Fi. Phones link up nearby.",
                    screens=[("home", .45, .57, 1.65, 1.80), ("offline", .5, .22, 1.10, 1.18)]),
    "cred": dict(kicker="ROAD CRED", head="Earn Road cred & *patches.*",
                 sub="From verified km. Speed never counts.",
                 screens=[("reveal", .5, .40, 1.0, 1.08), ("cred", .5, .30, 1.04, 1.10)]),
    "report": dict(kicker="RIDE REPORT", head="Relive *every* *ride.*",
                   sub="Ride report and group replay",
                   screens=[("trip", .5, .32, 1.0, 1.10)]),
}

FORMATS = {
    "reel30": dict(W=1080, H=1920, hook=2.6, beat=2.7, end=3.4,
                   beats=["group", "sos", "crash", "intercom", "plan", "club", "offline", "cred", "report"]),
    "reel15": dict(W=1080, H=1920, hook=2.2, beat=2.5, end=2.8,
                   beats=["group", "sos", "crash", "intercom"]),
    "square20": dict(W=1080, H=1080, hook=2.2, beat=2.55, end=2.6,
                     beats=["group", "sos", "crash", "intercom", "plan", "report"]),
}

# ---------------- assets ----------------
_screen_cache = {}
def load_screen(name):
    if name not in _screen_cache:
        im = Image.open(SCR + f"{name}-636.webp").convert("RGB")
        _screen_cache[name] = np.asarray(im).astype(np.uint8)
    return _screen_cache[name]

SW, SH = 636, 1386; BZ = 20
PW, PH = SW + 2 * BZ, SH + 2 * BZ

def rounded_mask(w, h, r, ss=3):
    im = Image.new("L", (w * ss, h * ss), 0)
    ImageDraw.Draw(im).rounded_rectangle([0, 0, w * ss - 1, h * ss - 1], r * ss, fill=255)
    return np.asarray(im.resize((w, h), Image.LANCZOS)).astype(np.float32) / 255.0

def build_phone():
    outer = rounded_mask(PW, PH, 78)
    inner = rounded_mask(SW, SH, 58)
    body = np.zeros((PH, PW, 3), np.float32)
    # dark body with subtle vertical sheen
    g = np.linspace(0, 1, PW)[None, :, None]
    body[:] = (np.array([22, 26, 28]) + 18 * np.exp(-((g - 0.15) / 0.08) ** 2)).astype(np.float32)
    # rim highlight
    rim = outer - rounded_mask(PW, PH, 78)  # placeholder zero
    edge = cv2.erode((outer > .5).astype(np.uint8), np.ones((5, 5), np.uint8))
    rimmask = ((outer > .5).astype(np.float32) - edge.astype(np.float32))[..., None]
    body = body * (1 - rimmask) + np.array([90, 104, 108], np.float32) * rimmask
    return body, outer, inner

PHONE_BODY, PHONE_OUTER, PHONE_INNER = build_phone()
INNER3 = PHONE_INNER[..., None]

def screen_content(name, fx, fy, z):
    s = load_screen(name)
    cw, ch = SW / z, SH / z
    x0 = clamp(fx * SW - cw / 2, 0, SW - cw); y0 = clamp(fy * SH - ch / 2, 0, SH - ch)
    M = np.array([[z, 0, -x0 * z], [0, z, -y0 * z]], np.float32)
    return cv2.warpAffine(s, M, (SW, SH), flags=cv2.INTER_LINEAR, borderMode=cv2.BORDER_REPLICATE).astype(np.float32)

def phone_rgba(content):
    rgb = PHONE_BODY.copy()
    sub = rgb[BZ:BZ + SH, BZ:BZ + SW]
    rgb[BZ:BZ + SH, BZ:BZ + SW] = content * INNER3 + sub * (1 - INNER3)
    # tiny camera dot
    cv2.circle(rgb, (PW // 2, BZ + 26), 9, (10, 10, 12), -1, cv2.LINE_AA)
    return rgb, PHONE_OUTER

# ---------------- compositing helpers ----------------
def blend_rgba(canvas, rgb, alpha, x, y, opacity=1.0):
    """canvas float32 HxWx3; rgb float hxwx3; alpha float hxw in 0..1"""
    H, W = canvas.shape[:2]; h, w = alpha.shape
    x, y = int(round(x)), int(round(y))
    x0, y0 = max(0, x), max(0, y); x1, y1 = min(W, x + w), min(H, y + h)
    if x1 <= x0 or y1 <= y0 or opacity <= 0: return
    a = alpha[y0 - y:y1 - y, x0 - x:x1 - x, None] * opacity
    c = canvas[y0:y1, x0:x1]
    canvas[y0:y1, x0:x1] = c + (rgb[y0 - y:y1 - y, x0 - x:x1 - x] - c) * a

def draw_phone(canvas, rgb, alpha, cx, cy, scale, yaw=0.0, roll=0.0, opacity=1.0):
    """yaw in radians: simulated 3D turn via perspective; roll rotation in degrees"""
    w, h = PW * scale, PH * scale
    k = 0.16 * math.sin(yaw)  # side shrink
    cw = w * math.cos(yaw) / 2
    hl = h / 2 * (1 - k) if k > 0 else h / 2
    hr = h / 2 * (1 + k) if k < 0 else h / 2
    pts = np.array([[-cw, -hl], [cw, -hr], [cw, hr], [-cw, hl]], np.float32)
    r = math.radians(roll); R = np.array([[math.cos(r), -math.sin(r)], [math.sin(r), math.cos(r)]], np.float32)
    pts = pts @ R.T + np.array([cx, cy], np.float32)
    H, W = canvas.shape[:2]
    m = int(90 * scale) + 10
    bx0, by0 = int(max(0, pts[:, 0].min() - m)), int(max(0, pts[:, 1].min() - m))
    bx1, by1 = int(min(W, pts[:, 0].max() + m)), int(min(H, pts[:, 1].max() + m))
    if bx1 <= bx0 or by1 <= by0: return
    src = np.array([[0, 0], [PW, 0], [PW, PH], [0, PH]], np.float32)
    M = cv2.getPerspectiveTransform(src, pts - np.array([bx0, by0], np.float32))
    bw, bh = bx1 - bx0, by1 - by0
    wr = cv2.warpPerspective(rgb, M, (bw, bh), flags=cv2.INTER_AREA if scale < .7 else cv2.INTER_LINEAR)
    wa = cv2.warpPerspective(alpha, M, (bw, bh), flags=cv2.INTER_LINEAR)
    # soft shadow (computed small)
    sm = cv2.resize(wa, (max(1, bw // 6), max(1, bh // 6)), interpolation=cv2.INTER_AREA)
    sm = cv2.GaussianBlur(sm, (0, 0), 6)
    pad = int(60 * scale)
    sh = cv2.resize(sm, (bw, bh), interpolation=cv2.INTER_LINEAR) * 0.55
    # shift shadow down/right inside the same box (no hard edges)
    Ms = np.float32([[1, 0, pad * 0.35], [0, 1, pad]])
    sh = cv2.warpAffine(sh, Ms, (bw, bh))
    blend_rgba(canvas, np.zeros((bh, bw, 3), np.float32) + np.array([2, 20, 24], np.float32), sh,
               bx0, by0, opacity)
    blend_rgba(canvas, wr, wa, bx0, by0, opacity)

class Text:
    """pre-rendered text sprite (RGB + alpha)"""
    def __init__(self, s, size, weight=800, color=WHITE, tracking=0):
        f = font(size, weight)
        l, t, r, b = f.getbbox(s)
        asc, desc = f.getmetrics()
        w = r + 4 + tracking * len(s); h = asc + desc + 8
        im = Image.new("L", (int(w) + 4, h), 0)
        d = ImageDraw.Draw(im)
        if tracking:
            x = 0
            for ch in s:
                d.text((x, 2), ch, font=f, fill=255); x += f.getlength(ch) + tracking
        else:
            d.text((0, 2), s, font=f, fill=255)
        self.a = np.asarray(im).astype(np.float32) / 255
        self.rgb = np.zeros(self.a.shape + (3,), np.float32) + np.array(color, np.float32)
        self.w, self.h = self.a.shape[1], self.a.shape[0]
        self.asc = asc

    def put(self, canvas, x, y, opacity=1.0):
        blend_rgba(canvas, self.rgb, self.a, x, y, opacity)

def layout_words(text, size, maxw, weight=800, base=WHITE, hi=AMBER, line_h=1.08):
    """text with *word* highlights -> list of (sprite, x, y) relative, block w,h; left-aligned lines"""
    f = font(size, weight); space = f.getlength(" ")
    words = text.split(" ")
    sprites = []
    for wd in words:
        h = wd.startswith("*") and wd.endswith("*")
        sprites.append(Text(wd.strip("*"), size, weight, hi if h else base))
    lines, cur, cw = [], [], 0
    for sp in sprites:
        ww = sp.w - 4
        if cur and cw + space + ww > maxw:
            lines.append((cur, cw)); cur, cw = [], 0
        cw = cw + (space if cur else 0) + ww; cur.append(sp)
    if cur: lines.append((cur, cw))
    out = []; lh = int(size * line_h)
    for li, (ln, lw) in enumerate(lines):
        x = 0
        for sp in ln:
            out.append((sp, x, li * lh, li, lw)); x += sp.w - 4 + space
    blockw = max(lw for _, lw in lines)
    return out, blockw, lh * len(lines)

# ---------------- background ----------------
def make_bg(W, H):
    y = np.linspace(0, 1, H)[:, None, None]; x = np.linspace(0, 1, W)[None, :, None]
    top = np.array(TEAL_D, np.float32); bot = np.array(DEEP, np.float32)
    bg = top * (1 - y) + bot * y + np.zeros((H, W, 3), np.float32)
    glow = np.exp(-(((x - .5) / .55) ** 2 + ((y - .38) / .35) ** 2))
    bg = bg + (np.array(TEAL_L, np.float32) - top) * 0.45 * glow
    # fine noise / vignette
    vig = 1 - 0.28 * (((x - .5) / .7) ** 2 + ((y - .5) / .8) ** 2)
    return np.clip(bg * vig, 0, 255).astype(np.float32)

def lane_line(canvas, x, t, speed, color, opacity, dash=90, gap=80, width=10):
    H = canvas.shape[0]; per = dash + gap
    off = (t * speed) % per
    x0 = int(x - width / 2)
    y = -per + off
    while y < H:
        a, b = int(max(0, y)), int(min(H, y + dash))
        if b > a:
            c = canvas[a:b, x0:x0 + width]
            canvas[a:b, x0:x0 + width] = c + (np.array(color, np.float32) - c) * opacity
        y += per

def lane_wipe(canvas, p, color=AMBER):
    """amber lane-mark sweep across the frame, p 0..1 (band travels right->left, slanted)"""
    if p <= 0 or p >= 1: return
    H, W = canvas.shape[:2]
    cx = W * 1.6 - p * W * 2.2  # band centre
    bandw = W * 0.55
    # rows of slanted dashes
    nrows = 7 if H > W else 5
    for i in range(nrows):
        yc = int((i + 0.5) * H / nrows)
        shift = (i % 2) * 120
        thick = int(H / nrows * 0.22)
        for k in range(-3, 4):
            x0 = int(cx + k * 260 + shift - (yc - H / 2) * 0.35)
            x1 = x0 + 170
            if x1 < cx - bandw or x0 > cx + bandw: continue
            xa, xb = max(0, x0), min(W, x1)
            if xb <= xa: continue
            ya, yb = max(0, yc - thick // 2), min(H, yc + thick // 2)
            canvas[ya:yb, xa:xb] = np.array(color, np.float32)

def rounded_box(w, h, r, color):
    a = rounded_mask(w, h, r)
    return np.zeros((h, w, 3), np.float32) + np.array(color, np.float32), a

# ---------------- scenes ----------------
class Scene:
    def __init__(self, fmt):
        self.F = FORMATS[fmt]; self.fmt = fmt
        self.W, self.H = self.F["W"], self.F["H"]
        self.sq = self.W == self.H
        self.bg = make_bg(self.W, self.H)
        self.timeline = []
        t = 0.0
        self.timeline.append(("hook", t, self.F["hook"])); t += self.F["hook"]
        for b in self.F["beats"]:
            self.timeline.append((b, t, self.F["beat"])); t += self.F["beat"]
        self.timeline.append(("end", t, self.F["end"])); t += self.F["end"]
        self.total = t
        self.cuts = [s for _, s, _ in self.timeline[1:]]
        self._prep()

    def _prep(self):
        W, H, sq = self.W, self.H, self.sq
        # captions per beat
        self.caps = {}
        for i, b in enumerate(self.F["beats"]):
            B = BEATS[b]
            if sq:
                maxw, hs, ss = 470, 76, 34
            else:
                maxw, hs, ss = W - 80 - 170, 88, 38
            words, bw, bh = layout_words(B["head"], hs, maxw)
            sub_words, sbw, sbh = layout_words(B["sub"], ss, maxw + (0 if sq else 70), weight=500, base=(214, 236, 238))
            kick = Text(f"{i + 1:02d}  ·  {B['kicker']}", 30 if not sq else 26, 800, AMBER, tracking=3)
            self.caps[b] = (words, bw, bh, sub_words, sbw, sbh, kick)
        # hook
        hsz = 104 if not sq else 92
        maxw = 800 if not sq else 780
        self.hook1 = layout_words("Riding with your *gang* this weekend?", hsz, maxw)
        self.hook2 = layout_words("Bring the whole pack home safe.", 46 if not sq else 40, maxw, weight=600, base=(214, 236, 238))
        # end card
        icon = Image.open(ICON).convert("RGB")
        isz = 250 if not sq else 190
        self.icon_rgb = np.asarray(icon.resize((isz, isz), Image.LANCZOS)).astype(np.float32)
        self.icon_a = rounded_mask(isz, isz, int(isz * 0.22))
        self.isz = isz
        self.e_name = Text("CoRoute", 120 if not sq else 100, 800, WHITE)
        self.e_l1 = Text("Ride together.", 96 if not sq else 80, 800, WHITE)
        self.e_l2 = Text("Ride safe.", 96 if not sq else 80, 800, AMBER)
        self.e_pill_t = Text("FREE ON GOOGLE PLAY", 44 if not sq else 38, 800, DEEP, tracking=2)
        pw, ph = self.e_pill_t.w + 90, self.e_pill_t.h + 34
        self.e_pill = rounded_box(pw, ph, ph // 2, AMBER)
        self.e_search = Text("Search \u201cCoRoute\u201d", 52 if not sq else 44, 700, WHITE)
        self.e_tag = Text("Motorcycle group & solo ride safety", 36 if not sq else 30, 500, (190, 222, 226))

    # phone placement per format
    def phone_place(self):
        if self.sq:
            return dict(cx=self.W * 0.735, cy=self.H * 0.5, scale=0.585)
        return dict(cx=self.W / 2, cy=1305, scale=0.78)

    def caption_origin(self, bw, bh, sbh):
        if self.sq:
            return 70, self.H * 0.5 - (bh + sbh + 70) / 2 + 30
        return 80, 300

    # -------- frame --------
    def frame(self, t):
        c = self.bg.copy()
        W, H = self.W, self.H
        # find scene
        for name, s, d in self.timeline:
            if s <= t < s + d or name == "end":
                if s <= t < s + d or (name == "end" and t >= s):
                    break
        u = t - s
        # lane lines (road motif)
        speed = 900 if name == "hook" else 260
        lop = 0.06 if name in ("hook", "end") else 0.03
        if not self.sq:
            lane_line(c, W // 2, t, speed, (255, 255, 255), lop, width=10)
        else:
            lane_line(c, int(W * 0.5), t, speed, (255, 255, 255), 0.05, width=8)
        if name == "hook":
            self.draw_hook(c, u, d)
        elif name == "end":
            self.draw_end(c, u, d)
        else:
            self.draw_beat(c, name, u, d)
        # amber lane-mark wipe around each cut
        for cut in self.cuts:
            p = (t - (cut - 0.28)) / 0.56
            if 0 < p < 1: lane_wipe(c, p)
        return np.clip(c, 0, 255).astype(np.uint8)

    def draw_words(self, c, words, ox, oy, u, start, stagger=0.06, dur=0.32, rise=46, out_t=None, center_w=None, blockw=None):
        for k, (sp, x, y, li, lw) in enumerate(words):
            p = eo((u - start - k * stagger) / dur)
            if p <= 0: continue
            op = p
            dy = (1 - p) * rise
            if out_t is not None:
                q = clamp((u - out_t) / 0.25)
                op *= 1 - q; dy -= q * 30
            xx = ox + x
            if center_w is not None:
                xx = ox + (center_w - lw) / 2 + x
            sp.put(c, xx, oy + y + dy, op)

    def draw_hook(self, c, u, d):
        W, H = self.W, self.H
        # side lanes rushing (like a road)
        for xf in (0.06, 0.94):
            lane_line(c, int(W * xf), u, 1400, AMBER, 0.85 * eo(u / 0.4) * (1 - clamp((u - d + 0.3) / 0.3)), dash=120, gap=110, width=14)
        words, bw, bh = self.hook1
        w2, bw2, bh2 = self.hook2
        cy = H * 0.47 if not self.sq else H * 0.46
        oy = cy - (bh + bh2 + 50) / 2
        out = d - 0.3
        self.draw_words(c, words, (W - (800 if not self.sq else 780)) / 2, oy, u, 0.1, stagger=0.11, dur=0.35, rise=70,
                        out_t=out, center_w=(800 if not self.sq else 780))
        self.draw_words(c, w2, (W - (800 if not self.sq else 780)) / 2, oy + bh + 50, u, 1.05, stagger=0.05,
                        out_t=out, center_w=(800 if not self.sq else 780))

    def draw_beat(self, c, name, u, d):
        B = BEATS[name]
        words, bw, bh, sw_, sbw, sbh, kick = self.caps[name]
        ox, oy = self.caption_origin(bw, bh, sbh)
        out_t = d - 0.30
        # kicker + amber dashes
        kp = eo((u - 0.05) / 0.3); kq = clamp((u - out_t) / 0.25)
        kick.put(c, ox + (1 - kp) * -40, oy, kp * (1 - kq))
        hy = oy + kick.h + 18
        self.draw_words(c, words, ox, hy, u, 0.12, out_t=out_t)
        # dashed underline that draws in
        ul_y = int(hy + bh + 30)
        prog = eo((u - 0.35) / 0.5) * (1 - kq)
        nd = 5
        for k in range(nd):
            seg = clamp(prog * nd - k)
            if seg <= 0: continue
            x0 = int(ox + k * 64); x1 = int(x0 + 42 * seg)
            c[ul_y:ul_y + 9, x0:x1] = c[ul_y:ul_y + 9, x0:x1] * (1 - 0.95) + np.array(AMBER, np.float32) * 0.95
        self.draw_words(c, sw_, ox, ul_y + 30, u, 0.45, stagger=0.025, dur=0.3, rise=20, out_t=out_t)
        # phone
        P = self.phone_place()
        pin = eo(u / 0.45); pout = ei((u - (d - 0.32)) / 0.32)
        W = self.W
        dx = (1 - pin) * W * 0.9 - pout * W * 0.95
        yaw = (1 - pin) * -0.55 + pout * 0.55 + 0.10 * math.sin(u * 1.6)
        roll = (1 - pin) * 6 - pout * 6 + 1.6 * math.sin(u * 1.1 + 0.5)
        bob = 9 * math.sin(u * 2.2)
        scr = B["screens"]
        prog_ = clamp(u / d)
        if len(scr) == 1:
            n, fx, fy, z0, z1 = scr[0]
            content = screen_content(n, fx, fy, z0 + (z1 - z0) * eio(prog_))
        else:
            sw = 0.48 * d  # crossfade around the middle
            mix = eio((u - sw) / 0.35)
            a = scr[0]; b = scr[1]
            if mix < 1:
                ca = screen_content(a[0], a[1], a[2], a[3] + (a[4] - a[3]) * eio(clamp(u / (sw + 0.35))))
            if mix > 0:
                ub = clamp((u - sw) / (d - sw))
                cb = screen_content(b[0], b[1], b[2], b[3] + (b[4] - b[3]) * eio(ub))
            content = ca if mix <= 0 else cb if mix >= 1 else ca * (1 - mix) + cb * mix
        rgb, alpha = phone_rgba(content)
        sc = P["scale"] * (0.94 + 0.06 * pin) * (1 + 0.015 * prog_)
        draw_phone(c, rgb, alpha, P["cx"] + dx, P["cy"] + bob, sc, yaw, roll)

    def draw_end(self, c, u, d):
        W, H = self.W, self.H
        sq = self.sq
        cy0 = 360 if not sq else 85
        ip = eback((u - 0.05) / 0.45)
        # icon with pop
        if ip > 0:
            s = max(0.01, ip)
            isz = max(2, int(self.isz * s))
            rgb = cv2.resize(self.icon_rgb, (isz, isz), interpolation=cv2.INTER_AREA)
            a = cv2.resize(self.icon_a, (isz, isz), interpolation=cv2.INTER_AREA)
            blend_rgba(c, rgb, a, W / 2 - isz / 2, cy0 + self.isz / 2 - isz / 2, clamp(ip * 1.4))
        y = cy0 + self.isz + (40 if not sq else 26)
        def show(sp, y, start, rise=40):
            p = eo((u - start) / 0.35)
            if p > 0: sp.put(c, W / 2 - sp.w / 2, y + (1 - p) * rise, p)
            return y + sp.h
        y = show(self.e_name, y, 0.25) + (34 if not sq else 18)
        y = show(self.e_l1, y, 0.45) - 6
        y = show(self.e_l2, y, 0.6) + (56 if not sq else 34)
        # pill
        p = eback((u - 0.85) / 0.4)
        prgb, pa = self.e_pill
        if p > 0:
            ph, pw = pa.shape
            s = max(0.05, p)
            nw, nh = max(2, int(pw * s)), max(2, int(ph * s))
            blend_rgba(c, cv2.resize(prgb, (nw, nh)), cv2.resize(pa, (nw, nh)), W / 2 - nw / 2, y + ph / 2 - nh / 2, clamp(p * 1.5))
            if p > 0.7:
                self.e_pill_t.put(c, W / 2 - self.e_pill_t.w / 2 + 2, y + (ph - self.e_pill_t.h) / 2 + 2, clamp((p - 0.7) / 0.3))
        y += pa.shape[0] + (40 if not sq else 26)
        y = show(self.e_search, y, 1.1, 20) + (22 if not sq else 12)
        y = show(self.e_tag, y, 1.3, 15)
        # slow amber lane marks at bottom edge motif
        bar_y = int(y + (40 if not sq else 24))
        prog = eo((u - 0.2) / 0.8)
        for k in range(7):
            x0 = int(W / 2 - 3.5 * 120 + k * 120 + 20)
            seg = clamp(prog * 7 - k)
            if seg > 0:
                c[bar_y:bar_y + 10, x0:x0 + int(80 * seg)] = np.array(AMBER, np.float32)


def render_video(fmt, out):
    import imageio_ffmpeg
    sc = Scene(fmt)
    n = int(round(sc.total * FPS))
    w = imageio_ffmpeg.write_frames(out, (sc.W, sc.H), fps=FPS, codec="libx264", pix_fmt_out="yuv420p",
                                    quality=None, macro_block_size=8,
                                    output_params=["-crf", "19", "-preset", "medium", "-profile:v", "high",
                                                   "-movflags", "+faststart"])
    w.send(None)
    for i in range(n):
        w.send(sc.frame(i / FPS))
        if i % 60 == 0: print(f"{fmt} {i}/{n}", flush=True)
    w.close()
    with open(out + ".cuts.txt", "w") as f:
        f.write(f"{sc.total}\n" + "\n".join(str(x) for x in sc.cuts))
    print("done", out, sc.total)


def render_frames(fmt, times, outdir):
    sc = Scene(fmt)
    for t in times:
        Image.fromarray(sc.frame(t)).save(os.path.join(outdir, f"{fmt}_{t:05.2f}.png"))


def render_cover(out):
    sc = Scene("reel30")
    W, H = sc.W, sc.H
    c = sc.bg.copy()
    lane_line(c, W // 2, 0.3, 0, (255, 255, 255), 0.06)
    # phone (tilted) lower half
    content = screen_content("ride", .5, .42, 1.0)
    rgb, a = phone_rgba(content)
    draw_phone(c, rgb, a, W / 2 + 40, 1260, 0.62, yaw=0.22, roll=4)
    # second phone behind-left (SOS)
    content2 = screen_content("hold", .5, .3, 1.0)
    rgb2, a2 = phone_rgba(content2)
    # draw behind: re-render in order
    c = sc.bg.copy(); lane_line(c, W // 2, 0.3, 0, (255, 255, 255), 0.035)
    draw_phone(c, rgb2, a2, W / 2 - 230, 1400, 0.50, yaw=-0.3, roll=-7)
    draw_phone(c, rgb, a, W / 2 + 120, 1360, 0.58, yaw=0.25, roll=5)
    # header: icon + name
    isz = 120
    icon = cv2.resize(sc.icon_rgb, (isz, isz), interpolation=cv2.INTER_AREA); ia = rounded_mask(isz, isz, 27)
    name = Text("CoRoute", 84, 800)
    tw = isz + 26 + name.w
    x0 = W / 2 - tw / 2
    blend_rgba(c, icon, ia, x0, 255)
    name.put(c, x0 + isz + 26, 255 + (isz - name.h) / 2)
    words, bw, bh = layout_words("Riding with your *gang* this weekend?", 100, W - 170)
    for sp, x, y, li, lw in words:
        sp.put(c, 85 + (W - 170 - lw) / 2 + x, 415 + y)
    # pill
    t = Text("FREE ON GOOGLE PLAY", 36, 800, DEEP, tracking=2)
    pw, ph = t.w + 70, t.h + 26
    prgb, pa = rounded_box(pw, ph, ph // 2, AMBER)
    py = 415 + bh + 40
    blend_rgba(c, prgb, pa, W / 2 - pw / 2, py)
    t.put(c, W / 2 - t.w / 2 + 2, py + (ph - t.h) / 2 + 2)
    Image.fromarray(np.clip(c, 0, 255).astype(np.uint8)).save(out)
    print("cover", out)


if __name__ == "__main__":
    fmt, out = sys.argv[1], sys.argv[2]
    if fmt == "cover":
        render_cover(out)
    elif len(sys.argv) > 3 and sys.argv[3] == "--frames":
        render_frames(fmt, [float(x) for x in sys.argv[4].split(",")], out)
    else:
        render_video(fmt, out)
