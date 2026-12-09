#!/usr/bin/env python3
"""워치 화면 자동 캡처 — 제출 전 글꼴 잘림·원형 화면 점검용(dev-docs/wear-release-checklist.md 3절).

워치 에뮬레이터에서 글꼴 1.0과 1.3(최대)으로 주요 화면을 PNG로 저장하고,
원형으로 자른 캡처와 비교 시트(sheet.png: 화면별 1.0 | 1.3)를 만든다.
폰 없이 화면을 채우려고 디버그 빌드의 예시 데이터(WearMainActivity.loadDemo)를 쓴다.

사용 예:
    py -3.13 tools/wear_capture.py                 # 빌드·설치 후 캡처
    py -3.13 tools/wear_capture.py --no-build      # 설치된 디버그 앱으로 캡처
    py -3.13 tools/wear_capture.py --scales 1.3    # 특정 글꼴 배율만

결과: build/wear_capture/<날짜시각>/  (1.0_counter.png, 1.3_counter.png, ..., sheet.png)
"""
import argparse
import datetime
import os
import subprocess
import sys
import time

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
SDK = os.environ.get("ANDROID_HOME") or r"D:\TMP\AndroidSDK"
ADB = os.path.join(SDK, "platform-tools", "adb.exe")
EMULATOR = os.path.join(SDK, "emulator", "emulator.exe")
PKG = "com.sgchoisg.nakkda"
ACT = f"{PKG}/.WearMainActivity"
C = 227  # 454x454 화면 중앙(px). 320dpi → 1dp = 2px.

# (이름, am start extra, 시작 후 입력 동작)
# 동작: ("long", x, y) 길게 누르기 / ("tap", x, y)
SCENES = [
    ("splash", None, []),  # 시작 직후(스플래시는 짧아서 못 잡힐 수 있음)
    ("empty_counter", [], []),  # 폰 미연결·세션 없음
    ("counter", ["--ez", "demo", "true"], []),
    ("counter_single", ["--ez", "demo", "true", "--ei", "demo_n", "1"], []),
    ("menu", ["--ez", "demo", "true"], [("long", C, C)]),
    # 메뉴 1행 오른쪽 '카운터 초기화'(76x52dp 버튼 두 개, 가운데 기준) → 확인 화면(삭제는 누르지 않음)
    ("reset_confirm", ["--ez", "demo", "true"], [("long", C, C), ("tap", 311, 171)]),
    ("color_picker", ["--ez", "demo", "true"], [("long", 100, C)]),
    ("chart", ["--ez", "demo", "true", "--ei", "demo_page", "0"], []),
    ("chart_menu", ["--ez", "demo", "true", "--ei", "demo_page", "0"], [("long", C, C)]),
    ("camera_prompt", ["--ez", "demo", "true", "--ei", "demo_page", "2"], []),
    ("camera_photo", ["--ez", "demo", "true", "--es", "demo_cam", "photo"], []),
    ("camera_video", ["--ez", "demo", "true", "--es", "demo_cam", "video"], []),
    ("camera_rec", ["--ez", "demo", "true", "--es", "demo_cam", "rec"], []),
    ("camera_blackbox", ["--ez", "demo", "true", "--es", "demo_cam", "blackbox"], []),
    ("summary_dim", ["--ez", "demo", "true", "--ez", "demo_dim", "true"], []),
]


def adb(serial, *args, capture=False):
    cmd = [ADB, "-s", serial, *args]
    if capture:
        return subprocess.run(cmd, check=True, capture_output=True).stdout
    subprocess.run(cmd, check=True, stdout=subprocess.DEVNULL)


def find_watch():
    out = subprocess.run([ADB, "devices"], capture_output=True, text=True).stdout
    for line in out.splitlines()[1:]:
        parts = line.split()
        if len(parts) == 2 and parts[1] == "device" and parts[0].startswith("emulator-"):
            chars = subprocess.run([ADB, "-s", parts[0], "shell", "getprop", "ro.build.characteristics"],
                                   capture_output=True, text=True).stdout
            if "watch" in chars:
                return parts[0]
    return None


def start_emulator(avd):
    print(f"[에뮬레이터] {avd} 시작")
    subprocess.Popen([EMULATOR, "-avd", avd, "-no-snapshot-save"],
                     stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    for _ in range(180):
        time.sleep(2)
        s = find_watch()
        if s:
            boot = subprocess.run([ADB, "-s", s, "shell", "getprop", "sys.boot_completed"],
                                  capture_output=True, text=True).stdout.strip()
            if boot == "1":
                time.sleep(5)
                return s
    sys.exit("[오류] 워치 에뮬레이터가 6분 안에 부팅되지 않았습니다")


def build_and_install(serial):
    print("[빌드] :wear:assembleDebug")
    gradlew = os.path.join(ROOT, "android", "gradlew.bat")
    env = dict(os.environ)
    # Gradle은 JDK 11+ 필요 — 시스템 기본(Java 8) 대신 Flutter가 쓰는 Android Studio JBR.
    jbr = r"C:\Program Files\Android\Android Studio\jbr"
    if os.path.isdir(jbr):
        env["JAVA_HOME"] = jbr
    subprocess.run([gradlew, ":wear:assembleDebug"], cwd=os.path.join(ROOT, "android"), env=env, check=True)
    apk = os.path.join(ROOT, "build", "wear", "outputs", "apk", "debug", "wear-debug.apk")
    if not os.path.exists(apk):
        apk = os.path.join(ROOT, "android", "wear", "build", "outputs", "apk", "debug", "wear-debug.apk")
    print(f"[설치] {apk}")
    r = subprocess.run([ADB, "-s", serial, "install", "-r", apk], capture_output=True, text=True)
    if "INSTALL_FAILED_UPDATE_INCOMPATIBLE" in (r.stdout + r.stderr):
        # 에뮬레이터에 Play 스토어판(앱 서명 키가 다름)이 깔려 있으면 지우고 다시 설치.
        print("      서명이 다른 앱이 있어 에뮬레이터에서 제거 후 재설치")
        adb(serial, "uninstall", PKG)
        adb(serial, "install", apk)
    elif r.returncode != 0:
        sys.exit(f"[오류] 설치 실패: {r.stdout}{r.stderr}")


def run_scene(serial, extras, actions, out_png):
    adb(serial, "shell", "am", "force-stop", PKG)
    adb(serial, "shell", "input", "keyevent", "KEYCODE_WAKEUP")
    if extras is None:  # 스플래시: 대기 없이 바로 캡처
        adb(serial, "shell", "am", "start", "-n", ACT)
        time.sleep(0.15)
    else:
        adb(serial, "shell", "am", "start", "-W", "-n", ACT, *extras)
        time.sleep(2.0)  # 페이지 이동 애니메이션·데이터 반영 대기
        for act in actions:
            if act[0] == "long":
                adb(serial, "shell", "input", "swipe", str(act[1]), str(act[2]), str(act[1]), str(act[2]), "1000")
            else:
                adb(serial, "shell", "input", "tap", str(act[1]), str(act[2]))
            time.sleep(1.0)
        if any(e == "demo_dim" for e in extras):
            time.sleep(1.0)
    png = adb(serial, "exec-out", "screencap", "-p", capture=True)
    with open(out_png, "wb") as f:
        f.write(png)
    round_png(out_png)


def round_png(path):
    """실제 워치처럼 원형으로 잘라 저장한다(원 밖은 투명)."""
    try:
        from PIL import Image, ImageDraw
    except ImportError:
        return
    img = Image.open(path).convert("RGBA")
    mask = Image.new("L", img.size, 0)
    ImageDraw.Draw(mask).ellipse((0, 0, img.width - 1, img.height - 1), fill=255)
    img.putalpha(mask)
    img.save(path)


def make_sheet(out_dir, scales, names):
    try:
        from PIL import Image, ImageDraw
    except ImportError:
        print("[건너뜀] Pillow 없음 — sheet.png 생략(pip install pillow)")
        return
    cell, pad, label_h = 300, 10, 22
    w = pad + len(scales) * (cell + pad)
    h = label_h + len(names) * (cell + label_h + pad)
    sheet = Image.new("RGB", (w + 150, h), (40, 40, 40))
    d = ImageDraw.Draw(sheet)
    for ci, s in enumerate(scales):
        d.text((150 + pad + ci * (cell + pad), 4), f"font {s}", fill=(255, 255, 255))
    for ri, name in enumerate(names):
        y = label_h + ri * (cell + label_h + pad)
        d.text((6, y + cell // 2), name, fill=(255, 255, 255))
        for ci, s in enumerate(scales):
            p = os.path.join(out_dir, f"{s}_{name}.png")
            if not os.path.exists(p):
                continue
            img = Image.open(p).convert("RGBA").resize((cell, cell))
            x = 150 + pad + ci * (cell + pad)
            sheet.paste(img, (x, y), img)  # 원형 캡처(원 밖 투명)
    sheet.save(os.path.join(out_dir, "sheet.png"))


def main():
    ap = argparse.ArgumentParser(description="워치 화면 자동 캡처(글꼴 배율별)")
    ap.add_argument("--avd", default="nakkda_wear4", help="실행 중인 워치 에뮬레이터가 없을 때 시작할 AVD")
    ap.add_argument("--no-build", action="store_true", help="빌드·설치 생략(설치된 디버그 앱 사용)")
    ap.add_argument("--scales", default="1.0,1.3", help="글꼴 배율 목록(쉼표)")
    ap.add_argument("--only", default=None, help="이 화면들만(쉼표, 예: counter,chart)")
    args = ap.parse_args()

    serial = find_watch() or start_emulator(args.avd)
    print(f"[기기] {serial}")
    if not args.no_build:
        build_and_install(serial)

    scenes = SCENES
    if args.only:
        keep = set(args.only.split(","))
        scenes = [s for s in SCENES if s[0] in keep]
    scales = [s.strip() for s in args.scales.split(",")]
    out_dir = os.path.join(ROOT, "build", "wear_capture", datetime.datetime.now().strftime("%Y%m%d_%H%M%S"))
    os.makedirs(out_dir, exist_ok=True)

    orig = adb(serial, "shell", "settings", "get", "system", "font_scale", capture=True).decode().strip()
    adb(serial, "shell", "settings", "put", "system", "screen_off_timeout", "600000")
    try:
        for s in scales:
            adb(serial, "shell", "settings", "put", "system", "font_scale", s)
            time.sleep(1.0)
            for name, extras, actions in scenes:
                print(f"  font {s}  {name}")
                run_scene(serial, extras, actions, os.path.join(out_dir, f"{s}_{name}.png"))
    finally:
        # 에뮬레이터 글꼴 배율 원래대로
        restore = orig if orig and orig != "null" else "1.0"
        adb(serial, "shell", "settings", "put", "system", "font_scale", restore)
        adb(serial, "shell", "am", "force-stop", PKG)

    make_sheet(out_dir, scales, [n for n, _, _ in scenes])
    print(f"[완료] {out_dir}")


if __name__ == "__main__":
    main()
