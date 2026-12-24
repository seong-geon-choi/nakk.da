#!/usr/bin/env python3
"""Google Play 자동 업로드 스크립트 (androidpublisher v3).

서비스 계정 JSON 키로 인증 후 .aab 를 지정 트랙에 업로드한다.

사용 예:
    python tools/upload_to_play_store.py \
        --aab build/app/outputs/bundle/release/app-release.aab \
        --key C:/secrets/play-service-account.json \
        --track internal \
        --status draft

준비물:
  1) Google Cloud 서비스 계정 + JSON 키
  2) Play Console > 사용자 및 권한 에서 해당 서비스 계정 초대 후
     "앱 출시 관리" 권한 부여
  3) Google Play Android Developer API 사용 설정
"""
import argparse
import os
import re
import socket
import sys

# 대용량(.aab) 업로드 중 읽기 타임아웃 방지
socket.setdefaulttimeout(600)

try:
    from google.oauth2 import service_account
    from googleapiclient.discovery import build
    from googleapiclient.http import MediaFileUpload
    from googleapiclient.errors import HttpError
except ImportError as e:
    sys.exit(
        f"[오류] 필요한 라이브러리가 없습니다: {e}\n"
        "  pip install google-api-python-client google-auth"
    )

SCOPES = ["https://www.googleapis.com/auth/androidpublisher"]


def latest_release_notes(edits, package, edit_id, track):
    """track의 기존 릴리스 중 출시노트가 있는 가장 최신(versionCode 최대) 릴리스의 노트 반환."""
    info = edits.tracks().get(
        packageName=package, editId=edit_id, track=track
    ).execute()

    def max_vc(r):
        return max((int(v) for v in r.get("versionCodes") or [0]), default=0)

    for r in sorted(info.get("releases", []), key=max_vc, reverse=True):
        if r.get("releaseNotes"):
            return r["releaseNotes"]
    return None


def main() -> int:
    ap = argparse.ArgumentParser(description="Upload .aab to Google Play")
    ap.add_argument(
        "--aab",
        action="append",
        default=None,
        help=".aab 파일 경로. 여러 번 지정 가능(폰+워치 결합 릴리스: --aab 폰.aab --aab 워치.aab). "
             "업로드된 모든 번들의 versionCode가 같은 릴리스에 함께 배정된다.",
    )
    ap.add_argument(
        "--promote-version-code",
        action="append",
        type=int,
        default=None,
        help="새로 업로드하지 않고, 이미 올라간 이 versionCode를 --track에 배정(여러 번 지정 가능)",
    )
    ap.add_argument("--key", required=True, help="서비스 계정 JSON 키 경로")
    ap.add_argument("--package", default="com.sgchoisg.nakkda", help="패키지명")
    ap.add_argument(
        "--track",
        default="internal",
        help="출시 트랙 (기본: internal). 폰: internal/alpha/beta/production. "
             "Wear OS는 별도 폼팩터 트랙 wear:internal/wear:alpha/wear:beta/wear:production. "
             "폰+워치 결합 릴리스는 각 폼팩터 트랙에 따로 올려야 한다(워치 번들을 폰 트랙에 "
             "넣으면 'requires watch feature' 오류).",
    )
    ap.add_argument(
        "--status",
        default="draft",
        choices=["draft", "completed", "inProgress", "halted"],
        help="릴리스 상태 (기본: draft — 검토 후 수동 출시)",
    )
    ap.add_argument(
        "--copy-notes",
        action="store_true",
        help="이전 릴리스의 출시노트를 새 릴리스에 복사",
    )
    ap.add_argument(
        "--notes-file",
        default=None,
        help="이 UTF-8 텍스트 파일 내용을 출시노트로 사용(--notes-lang 언어, 기본 ko-KR). "
             "--copy-notes보다 우선",
    )
    ap.add_argument(
        "--notes-lang",
        default="ko-KR",
        help="--notes-file 출시노트의 언어 코드 (기본: ko-KR)",
    )
    ap.add_argument(
        "--notes-track",
        default=None,
        help="출시노트를 가져올 트랙 (기본: --track 과 동일)",
    )
    ap.add_argument(
        "--not-sent-for-review",
        action="store_true",
        help="검토 자동 제출 없이 커밋(대기 중 변경사항이 있어 자동 제출이 막힐 때). "
             "커밋 후 Play Console에서 수동으로 검토 제출",
    )
    ap.add_argument(
        "--listing-lang",
        default=None,
        help="tools/store_listing/<언어>/의 제목·간단한 설명·전체 설명을 같은 edit에 함께 반영"
             "(예: ko-KR). 따로 반영하면 제출이 둘로 나뉘어 앞 제출이 취소되므로 이 옵션을 쓴다.",
    )
    ap.add_argument(
        "--screenshot",
        action="append",
        default=None,
        help="스토어 등록정보에 추가할 스크린샷(24비트 PNG/JPEG). 여러 번 지정 가능. "
             "--screenshot-type/--screenshot-lang 적용. 같은 edit에 함께 커밋된다.",
    )
    ap.add_argument(
        "--screenshot-type",
        default="wearScreenshots",
        help="스크린샷 종류(기본 wearScreenshots): phoneScreenshots/wearScreenshots 등",
    )
    ap.add_argument(
        "--screenshot-lang",
        default="ko-KR",
        help="스크린샷 언어 코드(기본 ko-KR)",
    )
    ap.add_argument(
        "--screenshot-set",
        nargs="+",
        action="append",
        default=None,
        metavar=("TYPE", "FILE"),
        help="종류별 스크린샷 묶음: --screenshot-set phoneScreenshots a.png b.png. 여러 번 지정해 "
             "폰·워치 스크린샷을 한 edit에 함께 올린다(--screenshot-lang·--replace-screenshots 적용).",
    )
    ap.add_argument(
        "--replace-screenshots",
        action="store_true",
        help="--screenshot을 올리기 전에 같은 종류·언어의 기존 스크린샷을 모두 지운다"
             "(예: 네모난 옛 워치 스크린샷 교체). 같은 edit에서 처리돼 제출이 나뉘지 않는다.",
    )
    args = ap.parse_args()
    # (종류, [파일...]) 묶음으로 정리: --screenshot은 --screenshot-type 한 묶음, --screenshot-set은 각각.
    shot_sets = []
    if args.screenshot:
        shot_sets.append((args.screenshot_type, args.screenshot))
    for group in (args.screenshot_set or []):
        if len(group) < 2:
            sys.exit("[오류] --screenshot-set은 종류 뒤에 파일을 1개 이상 적어야 합니다.")
        shot_sets.append((group[0], group[1:]))
    if args.replace_screenshots and not shot_sets:
        sys.exit("[오류] --replace-screenshots는 새 스크린샷과 함께 써야 합니다(스크린샷이 0장이 됨).")

    # 등록정보는 업로드 전에 읽고 글자 수를 검사한다(초과면 아무것도 올리지 않음).
    listing = None
    if args.listing_lang:
        sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
        from update_store_listing import LIMITS, load_fields

        listing = load_fields(args.listing_lang)
        for key, limit in LIMITS.items():
            if len(listing[key]) > limit:
                sys.exit(f"[오류] 등록정보 {key} 글자 수 초과: {len(listing[key])}/{limit}")

    creds = service_account.Credentials.from_service_account_file(
        args.key, scopes=SCOPES
    )
    service = build("androidpublisher", "v3", credentials=creds, cache_discovery=False)
    edits = service.edits()

    try:
        edit_id = edits.insert(body={}, packageName=args.package).execute()["id"]
        print(f"[1/4] edit 생성: {edit_id}")

        aabs = args.aab or []
        promotes = args.promote_version_code or []
        if not aabs and not promotes:
            sys.exit("[오류] --aab 또는 --promote-version-code 중 하나는 필요합니다")

        version_codes = []
        for vc in promotes:
            version_codes.append(vc)
            print(f"[2/4] 번들 업로드 생략, 기존 versionCode={vc} 승격")
        for idx, aab in enumerate(aabs, 1):
            media = MediaFileUpload(
                aab,
                mimetype="application/octet-stream",
                resumable=True,
                chunksize=5 * 1024 * 1024,
            )
            request = edits.bundles().upload(
                packageName=args.package, editId=edit_id, media_body=media
            )
            response = None
            while response is None:
                status, response = request.next_chunk()
                if status:
                    print(f"      [{idx}/{len(aabs)}] 업로드 {int(status.progress() * 100)}%")
            version_codes.append(response["versionCode"])
            print(f"[2/4] 번들 업로드 완료: {aab} → versionCode={response['versionCode']}")

        # 출시 이름: 폰 p2081 / 워치 w2081 (워치 versionCode = 100000 + 폰 번호) + versionName
        prefix = "w" if args.track.startswith("wear:") else "p"
        vname = ""
        pubspec = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "pubspec.yaml")
        try:
            with open(pubspec, encoding="utf-8") as f:
                m = re.search(r"^version:\s*([^+\s]+)\+", f.read(), re.M)
                vname = f" ({m.group(1)})" if m else ""
        except OSError:
            pass
        name = "/".join(f"{prefix}{int(vc) % 100000}" for vc in version_codes) + vname
        release = {
            "name": name,
            "status": args.status,
            "versionCodes": [str(vc) for vc in version_codes],
        }
        print(f"      출시 이름: {name}")
        if args.notes_file:
            with open(args.notes_file, encoding="utf-8") as f:
                text = f.read().strip()
            release["releaseNotes"] = [
                {"language": args.notes_lang, "text": text}
            ]
            print(f"      출시노트 작성({args.notes_lang}): {args.notes_file}")
        elif args.copy_notes:
            src = args.notes_track or args.track
            notes = latest_release_notes(edits, args.package, edit_id, src)
            if notes:
                release["releaseNotes"] = notes
                langs = ", ".join(n.get("language", "?") for n in notes)
                print(f"      이전 출시노트 복사({src}): {langs}")
            else:
                print(f"      '{src}' 트랙에 복사할 출시노트가 없습니다.")

        edits.tracks().update(
            packageName=args.package,
            editId=edit_id,
            track=args.track,
            body={"track": args.track, "releases": [release]},
        ).execute()
        print(f"[3/4] 트랙 할당: {args.track} (status={args.status})")

        for shot_type, shots in shot_sets:
            if args.replace_screenshots:
                edits.images().deleteall(
                    packageName=args.package,
                    editId=edit_id,
                    language=args.screenshot_lang,
                    imageType=shot_type,
                ).execute()
                print(f"      기존 스크린샷 삭제({shot_type}/{args.screenshot_lang})")
            for shot in shots:
                mime = "image/jpeg" if shot.lower().endswith((".jpg", ".jpeg")) else "image/png"
                edits.images().upload(
                    packageName=args.package,
                    editId=edit_id,
                    language=args.screenshot_lang,
                    imageType=shot_type,
                    media_body=MediaFileUpload(shot, mimetype=mime, resumable=False),
                ).execute()
                print(f"      스크린샷 등록({shot_type}/{args.screenshot_lang}): {shot}")

        if listing is not None:
            edits.listings().update(
                packageName=args.package,
                editId=edit_id,
                language=args.listing_lang,
                body={"language": args.listing_lang, **listing},
            ).execute()
            print(f"      등록정보 반영({args.listing_lang}): 제목·간단한 설명·전체 설명")

        edits.commit(
            packageName=args.package,
            editId=edit_id,
            changesNotSentForReview=args.not_sent_for_review,
        ).execute()
        if args.not_sent_for_review:
            print("[4/4] 커밋 완료(검토 미제출). Play Console에서 검토 제출·출시하세요.")
        else:
            print("[4/4] 커밋 완료. Play Console에서 검토 후 출시하세요.")
        return 0

    except HttpError as e:
        print(f"[API 오류] {e}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
