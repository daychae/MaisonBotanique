# Maison Botanique 온실의 오르골 캐럴을 코드로 만들어요 (녹음 파일·저작권 음원 없이)
#
#   python3 Tools/make_carols.py
#
# 4곡을 한 번씩 (약 2분 49초), 마지막 곡의 잔향을 맨 앞으로 감아 넣어 이음매 없이 반복돼요
# MaisonBotanique/Carols.m4a : 오르골로 연주한 옛 캐롤 4곡 (곡은 모두 저작권이 끝난 전래·19세기 곡, 가사 없음)
#    고요한 밤(Gruber, 1818) → 징글벨(Pierpont, 1857) → 덱 더 홀스(웨일스 전래) → 위 위시 유 어 메리 크리스마스(영국 전래)
#    오르골 선율 + 부드러운 반주 + 넓은 유리 온실의 잔향
import math, os, random, struct, subprocess, wave
import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
APP = os.path.join(os.path.dirname(HERE), "MaisonBotanique")
SR = 44100


def write_wav(path, data):
    """data: (n,) 모노 또는 (n, 2) 스테레오, -1..1"""
    data = np.clip(data, -1, 1)
    ch = 1 if data.ndim == 1 else data.shape[1]
    pcm = (data * 32767).astype("<i2").tobytes()
    with wave.open(path, "wb") as w:
        w.setnchannels(ch); w.setsampwidth(2); w.setframerate(SR); w.writeframes(pcm)


# ---------------------------------------------------------------- 1) 분수 물소리
def fountain(seconds=30, seed=11):
    rng = np.random.default_rng(seed)
    n = seconds * SR
    f = np.fft.rfftfreq(n, 1 / SR)
    # 물이 부서지는 소리: 600Hz~6kHz 가 두툼하고, 아주 낮은 웅웅거림과 높은 쉬익 소리는 약하게
    shape = (f / 700) ** 1.2 / (1 + (f / 700) ** 1.2) / (1 + (f / 5500) ** 2.2)
    shape += 0.12 / (1 + (f / 220) ** 2) * (f > 40)          # 수반에 떨어지는 물의 낮은 울림
    spec = (rng.normal(size=f.size) + 1j * rng.normal(size=f.size)) * shape
    rush = np.fft.irfft(spec, n)
    # 물살의 세기가 0.3~5Hz 로 불규칙하게 오르내려요 (주기적인 버퍼라 이음매 없음)
    lf = (f > 0.3) & (f < 5)
    env = np.fft.irfft((rng.normal(size=f.size) + 1j * rng.normal(size=f.size)) * lf / np.maximum(f, 0.3), n)
    env = 1 + 0.22 * env / np.abs(env).max()
    rush = rush / np.abs(rush).max() * env

    drops = np.zeros(n)
    def bubbles(rate, fmin, fmax, amp, tau_k):
        count = int(rate * seconds)
        starts = rng.integers(0, n, count)
        f0s = np.exp(rng.uniform(math.log(fmin), math.log(fmax), count))
        amps = amp * rng.lognormal(0, 0.6, count)
        for s0, f0, a in zip(starts, f0s, amps):
            tau = tau_k * (1500 / f0) ** 0.8                  # 작은 방울(높은 소리)일수록 빨리 사라져요
            L = int(min(0.12, 5 * tau) * SR)
            t = np.arange(L) / SR
            freq = f0 * (1 + 0.9 * t / (3 * tau))             # 방울이 떠오르며 음이 살짝 올라가요
            phase = 2 * np.pi * np.cumsum(freq) / SR
            sig = a * np.sin(phase) * np.exp(-t / tau) * np.minimum(1, t * SR / 8)
            idx = (s0 + np.arange(L)) % n                     # 끝을 넘으면 처음으로 감아요
            np.add.at(drops, idx, sig)
    bubbles(1400, 900, 5200, 0.05, 0.006)     # 물 커튼이 수반에 떨어지는 잔 방울
    bubbles(90, 380, 1300, 0.09, 0.016)       # 꼭지 물이 윗접시에 떨어지는 굵은 방울
    out = 0.55 * rush + drops
    out = out - out.mean()
    return out / np.abs(out).max() * 0.7


# ---------------------------------------------------------------- 2) 캐롤
NOTE = {"C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11}
CHORD = {"C": [0, 4, 7], "F": [5, 9, 0], "G": [7, 11, 2], "G7": [7, 11, 2, 5], "D7": [2, 6, 9, 0],
         "E7": [4, 8, 11, 2], "Am": [9, 0, 4], "Dm": [2, 5, 9], "D": [2, 6, 9]}


def midi(name):
    pc = NOTE[name[0]]; rest = name[1:]
    if rest.startswith("#"): pc += 1; rest = rest[1:]
    elif rest.startswith("b"): pc -= 1; rest = rest[1:]
    return 12 * (int(rest) + 1) + pc


def parse(melody, beats_per_bar, pickup=0.0):
    """ "G4:1.5 A4:.5 G4:1 | E4:3" → [(midi 또는 None, 시작 박, 길이)] , 마디 길이를 확인해요"""
    notes, t = [], 0.0
    bars = [b.split() for b in melody.split("|")]
    for i, bar in enumerate(bars):
        length = 0.0
        for tok in bar:
            name, d = tok.split(":"); d = float(d)
            notes.append((None if name == "R" else midi(name), t, d)); t += d; length += d
        want = pickup if (i == 0 and pickup) else beats_per_bar
        assert abs(length - want) < 1e-6, f"마디 {i + 1} 길이 {length} (기대 {want})"
    return notes, t


def chords(spec, beats_per_bar, start=0.0):
    """ "C | C | G7:2 C:1" → [(근음 pc, 화음 pcs, 시작 박, 길이)]"""
    out, t = [], start
    for bar in spec.split("|"):
        toks = bar.split()
        if len(toks) == 1 and ":" not in toks[0]: toks = [f"{toks[0]}:{beats_per_bar}"]
        length = 0.0
        for tok in toks:
            name, d = tok.split(":"); d = float(d)
            out.append((CHORD[name][0], CHORD[name], t, d)); t += d; length += d
        assert abs(length - beats_per_bar) < 1e-6, f"화음 마디 길이 {length}"
    return out


def voice(f, vel, kind):
    """오르골 빗살(선율), 부드러운 첼레스타(화음), 둥근 저음"""
    if kind == "box":
        tau = float(np.clip(1.15 * (660 / f) ** 0.5, 0.35, 1.7))
        partials = [(1, 1.0), (2, 0.26), (3, 0.07), (4.16, 0.09), (5.43, 0.04)]
    elif kind == "celesta":
        tau = float(np.clip(1.5 * (440 / f) ** 0.4, 0.6, 2.0))
        partials = [(1, 1.0), (2, 0.16), (3, 0.04)]
    else:
        tau = 2.2
        partials = [(1, 1.0), (2, 0.22), (3, 0.05)]
    L = int(min(4.5, 5 * tau) * SR)
    t = np.arange(L) / SR
    sig = np.zeros(L)
    for k, a in partials:
        if f * k > SR / 2 - 500: continue
        sig += a * np.sin(2 * np.pi * f * k * t + random.random() * 6.28) * np.exp(-t * (1 + 0.9 * (k - 1)) / tau)
    sig *= np.minimum(1, t * SR / (60 if kind == "box" else 180))      # 오르골은 또렷하게, 반주는 부드럽게
    if kind == "box":                                                   # 빗살을 퉁기는 작은 소리
        click = np.random.default_rng(int(f)).normal(size=min(L, 120)) * np.exp(-np.arange(min(L, 120)) / 25)
        sig[:click.size] += 0.04 * np.diff(np.concatenate([[0], click]))
    return vel * sig


def render(song):
    bpm, bpb, mel, ch, shift = song["bpm"], song["bpb"], song["melody"], song["chords"], song["shift"]
    pickup = song.get("pickup", 0.0)
    notes, total = parse(mel, bpb, pickup)
    harmony = chords(ch, bpb, start=pickup)
    sec = 60 / bpm
    slow_from = total - 2 * bpb                       # 마지막 두 마디는 천천히 (리타르단도)
    def when(beat):
        if beat <= slow_from: return beat * sec
        x = beat - slow_from
        return slow_from * sec + (x + 0.18 * x * x / (2 * bpb)) * sec
    length = int((when(total) + 5) * SR)
    L = np.zeros(length); R = np.zeros(length)
    rnd = random.Random(song["seed"])
    def put(sig, start, pan):
        s = int(start * SR) + rnd.randint(-200, 200)                    # 사람이 감은 오르골처럼 살짝 흔들리는 박자
        s = max(0, s); e = min(length, s + sig.size)
        L[s:e] += sig[:e - s] * math.cos(pan); R[s:e] += sig[:e - s] * math.sin(pan)
    for m, b, d in notes:
        if m is None: continue
        f = 440 * 2 ** ((m + shift - 69) / 12)
        put(voice(f, 0.9 * rnd.uniform(0.85, 1.05) * (1.08 if d >= 2 else 1.0), "box"), when(b), 0.82)
    for root, pcs, b, d in harmony:
        bass = 48 + root if root <= 7 else 36 + root                     # 저음은 F2~G3 사이
        put(voice(440 * 2 ** ((bass - 69) / 12), 0.42, "bass"), when(b), 0.7)
        # 화음은 박마다 가볍게 (3/4 는 2·3박, 4/4 는 2·4박), 가운데 음역(C4~B4)
        offs = [1, 2] if bpb == 3 else [1, 3]
        for i, o in enumerate(o for o in offs if o < d):
            for pc in pcs[1:3] if i % 2 == 0 else pcs[:2]:
                put(voice(440 * 2 ** ((60 + pc - 69) / 12), 0.16, "celesta"), when(b + o), 0.62)
    return np.stack([L, R], axis=1)


def reverb(x, seconds=2.6, rt60=2.2, seed=3):
    """유리 온실의 긴 잔향: 낮은 소리는 오래, 높은 소리는 빨리 사라지는 두 겹 잔향 + 초기 반사"""
    rng = np.random.default_rng(seed)
    n = int(seconds * SR); t = np.arange(n) / SR
    out = np.zeros((x.shape[0] + n, 2))
    for c in range(2):
        noise = rng.normal(size=n)
        spec = np.fft.rfft(noise); f = np.fft.rfftfreq(n, 1 / SR)
        low = np.fft.irfft(spec / (1 + (f / 2500) ** 2), n); high = np.fft.irfft(spec * (f / 2500) ** 2 / (1 + (f / 2500) ** 2), n)
        ir = low * np.exp(-6.9 * t / rt60) + 0.5 * high * np.exp(-6.9 * t / (rt60 * 0.45))
        ir *= np.minimum(1, t / 0.02)                                    # 앞쪽 20ms 는 비워요 (방이 넓어요)
        for d, a in ((0.013, 0.5), (0.027, 0.35), (0.041, 0.28), (0.058, 0.2)):
            ir[int(d * SR) + c * 37] += a                                # 유리 벽의 초기 반사
        ir /= np.sqrt((ir ** 2).sum())
        m = x.shape[0] + n; size = 1 << (m - 1).bit_length()
        out[:, c] = np.fft.irfft(np.fft.rfft(x[:, c], size) * np.fft.rfft(ir, size), size)[:m]
    return out


SONGS = [
    # 고요한 밤 (3/4, 다장조)
    dict(name="Silent Night", bpm=76, bpb=3, shift=12, seed=1,
         melody="G4:1.5 A4:.5 G4:1 | E4:3 | G4:1.5 A4:.5 G4:1 | E4:3 | D5:2 D5:1 | B4:3 | C5:2 C5:1 | G4:3 |"
                "A4:2 A4:1 | C5:1.5 B4:.5 A4:1 | G4:1.5 A4:.5 G4:1 | E4:3 | A4:2 A4:1 | C5:1.5 B4:.5 A4:1 |"
                "G4:1.5 A4:.5 G4:1 | E4:3 | D5:2 D5:1 | F5:1.5 D5:.5 B4:1 | C5:3 | E5:3 |"
                "C5:1 G4:1 E4:1 | G4:1.5 F4:.5 D4:1 | C4:3 | R:3",
         chords="C | C | C | C | G7 | G7 | C | C | F | F | C | C | F | F | C | C | G7 | G7 | C | C | C | G7 | C | C"),
    # 징글벨 (4/4): 후렴만
    dict(name="Jingle Bells", bpm=150, bpb=4, shift=12, seed=2,
         melody=""
                + " | ".join(["E4:1 E4:1 E4:2 | E4:1 E4:1 E4:2 | E4:1 G4:1 C4:1.5 D4:.5 | E4:4 |"
                              "F4:1 F4:1 F4:1.5 F4:.5 | F4:1 E4:1 E4:1 E4:.5 E4:.5 | E4:1 D4:1 D4:1 E4:1 | D4:2 G4:2 |"
                              "E4:1 E4:1 E4:2 | E4:1 E4:1 E4:2 | E4:1 G4:1 C4:1.5 D4:.5 | E4:4 |"
                              "F4:1 F4:1 F4:1.5 F4:.5 | F4:1 E4:1 E4:1 E4:.5 E4:.5 | G4:1 G4:1 F4:1 D4:1 | C4:4"] * 1),
         chords=""
                + " | ".join(["C | C | C | C | F | C | D7 | G7 | C | C | C | C | F | C | G7 | C"] * 1)),
    # 덱 더 홀스 (4/4) 한 번
    dict(name="Deck the Halls", bpm=112, bpb=4, shift=0, seed=3,
         melody=" | ".join(["G5:1.5 F5:.5 E5:1 D5:1 | C5:1 D5:1 E5:1 C5:1 | D5:.5 E5:.5 F5:.5 D5:.5 E5:1.5 D5:.5 | C5:1 B4:1 C5:2 |"
                            "G5:1.5 F5:.5 E5:1 D5:1 | C5:1 D5:1 E5:1 C5:1 | D5:.5 E5:.5 F5:.5 D5:.5 E5:1.5 D5:.5 | C5:1 B4:1 C5:2 |"
                            "D5:1.5 E5:.5 F5:1 D5:1 | E5:1.5 F5:.5 G5:1 D5:1 | E5:.5 F#5:.5 G5:1 A5:.5 B5:.5 C6:1 | B5:1 A5:1 G5:2 |"
                            "G5:1.5 F5:.5 E5:1 D5:1 | C5:1 D5:1 E5:1 C5:1 | A5:.5 A5:.5 A5:.5 A5:.5 G5:1.5 F5:.5 | E5:1 D5:1 C5:2"] * 1),
         chords=" | ".join(["C | C | G7:2 C:2 | G7:2 C:2 | C | C | G7:2 C:2 | G7:2 C:2 |"
                            "G7 | C:2 G:2 | G:2 D7:2 | D7:2 G:2 | C | C | F:2 G7:2 | G7:2 C:2"] * 1)),
    # 위 위시 유 어 메리 크리스마스 (3/4, 못갖춘마디로 시작) 한 번
    dict(name="We Wish You a Merry Christmas", bpm=138, bpb=3, shift=12, seed=4, pickup=1.0,
         melody="G4:1 | " + " | ".join(
             ["C5:1 C5:.5 D5:.5 C5:.5 B4:.5 | A4:1 A4:1 A4:1 | D5:1 D5:.5 E5:.5 D5:.5 C5:.5 | B4:1 G4:1 G4:1 |"
              "E5:1 E5:.5 F5:.5 E5:.5 D5:.5 | C5:1 A4:1 G4:.5 G4:.5 | A4:1 D5:1 B4:1 | C5:2 G4:1 |"
              "C5:1 C5:1 C5:1 | B4:2 B4:1 | C5:1 B4:1 A4:1 | G4:2 D5:1 |"
              "E5:1 D5:1 C5:1 | G5:1 G4:1 G4:.5 G4:.5 | A4:1 D5:1 B4:1 | " + end
              for end in ("C5:3",)]),
         chords=" | ".join(["C | F | D7 | G | E7 | Am | Dm:1 G7:2 | C | C | G | F | C:2 G7:1 | Am | C | Dm:1 G7:2 | C"] * 1)),
]


def carols():
    """4곡을 한 번씩 (약 3분 이하). 곡 사이 2초 쉼, 마지막 곡의 잔향은 맨 앞으로 감아 넣어 반복할 때 이음매가 없어요"""
    gap = int(2.0 * SR)
    starts, mixes, pos = [], [], 0
    for song in SONGS:
        dry = render(song)
        wet = reverb(dry)
        mix = np.zeros_like(wet); mix[:dry.shape[0]] += 0.78 * dry; mix += 0.42 * wet
        mix /= np.abs(mix).max()
        starts.append(pos); mixes.append(mix)
        pos += dry.shape[0] + gap                      # 다음 곡은 이 곡 연주가 끝나고 2초 뒤에 (잔향은 겹쳐요)
        print("  ", song["name"], f"{dry.shape[0] / SR:.0f}s")
    total = pos
    out = np.zeros((total, 2))
    for st, m in zip(starts, mixes):
        idx = (st + np.arange(m.shape[0])) % total     # 끝을 넘는 잔향은 처음으로 감아요
        np.add.at(out, idx, m)
    print(f"  total {total / SR:.1f}s")
    return out / np.abs(out).max() * 0.89


if __name__ == "__main__":
    print("carols:")
    tmp = os.path.join(HERE, "Carols_tmp.wav"); out = os.path.join(APP, "Carols.m4a")
    write_wav(tmp, carols())
    subprocess.run(["afconvert", "-f", "m4af", "-d", "aac", "-b", "160000", tmp, out], check=True)
    os.remove(tmp)
    print("carols ->", out)
