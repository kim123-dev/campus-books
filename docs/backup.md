# 운영 DB 및 사진 볼륨 백업·복원 가이드

## 1. 백업 구조
- **DB 외부 공개 없음**: `DATABASE_PUBLIC_URL`을 사용하지 않고, Railway 앱 컨테이너 내부에서 `DATABASE_URL`로 `pg_dump`를 실행합니다.
- **PostgreSQL 버전 일치**: 운영 DB(PostgreSQL 18.x)와 맞추기 위해 `Dockerfile`에 `postgresql-client-18`을 설치합니다.
- **백업 실행 흐름**:
  1. GitHub Actions(`.github/workflows/backup.yml`)가 `POST /internal/backup` 호출 (`X-Backup-Token` 헤더, `hmac.compare_digest` 검증).
  2. 앱이 즉시 `202 Accepted`를 반환하고 백그라운드 스레드에서 잠금(`threading.Lock`)으로 동시 실행을 막으며 백업 수행:
     - DB: `pg_dump --format=custom --compress=9 --no-owner --no-privileges` → R2 `db/YYYY-MM-DD_HHMMSS.dump`
     - 사진(`include_uploads=true`일 때): `UPLOAD_DIR` 아래 `posts/`, `messages/`만 `tar.gz` 압축(`pending/` 제외) → R2 `uploads/YYYY-MM-DD_HHMMSS.tar.gz`
  3. GitHub Actions가 `GET /internal/backup/status`를 5초 간격으로 폴링해 `succeeded`/`failed`를 확인하고, 실패 시 워크플로도 실패 처리합니다.

## 2. 보관 정책 및 Cloudflare R2 Lifecycle 규칙
R2 무료 구간(월 10 GB, 송신 0원)을 넘지 않도록 아래 주기와 만료 규칙을 사용합니다.
- **DB (`db/` 접두사)**: 매일 새벽 04:00 KST 백업, **30일 보관**
- **사진 (`uploads/` 접두사)**: 매주 일요일 새벽 04:00 KST 백업, **28일(4주) 보관**
  - 볼륨 상한(500 MB)이 가득 차도 4주 보관 시 최대 2 GB로 R2 무료 10 GB 이내에 안전하게 유지됩니다.

**R2 버킷 Lifecycle 설정 (Cloudflare 대시보드 → R2 → 버킷 → Settings → Object lifecycle rules)**:
1. 규칙 1: Prefix `db/`, Action `Delete uploaded objects` → **30 days**
2. 규칙 2: Prefix `uploads/`, Action `Delete uploaded objects` → **28 days**

## 3. 60일 비활성 및 실패 알림 대비 (외부 서비스 추가 없음)
- **실패 즉시 알림**: GitHub 계정 설정(`Settings → Notifications → Actions`)에서 `Email` 알림을 켜 두면, 백업 실패 시 GitHub가 즉시 이메일을 보냅니다.
- **60일 커밋 비활성 대비**: GitHub Actions는 60일간 커밋이 없으면 `schedule` 트리거를 자동 일시 중지하고 저장소 소유자에게 이메일을 보냅니다.
  - 메일을 받으면 GitHub 저장소 → `Actions` → `Daily Production Backup` → **Enable workflow**를 클릭해 재활성화합니다.
  - 또는 월 1회 수동 복원 리허설·점검 시 Actions 탭에서 실행 기록을 확인합니다.

## 4. 필요한 환경 변수
### Railway (`campus-books` 서비스 Variables)
- `BACKUP_TOKEN`: 32자 이상 랜덤 문자열 (예: `python -c "import secrets; print(secrets.token_urlsafe(32))"`)
- `R2_ENDPOINT`: `https://<ACCOUNT_ID>.r2.cloudflarestorage.com`
- `R2_BUCKET`: 생성한 R2 버킷 이름 (예: `campus-books-backups`)
- `R2_ACCESS_KEY_ID`: R2 API Token의 Access Key ID
- `R2_SECRET_ACCESS_KEY`: R2 API Token의 Secret Access Key

### GitHub Repository Secrets (`Settings → Secrets and variables → Actions`)
- `APP_URL`: `https://campus-books.up.railway.app`
- `BACKUP_TOKEN`: Railway에 넣은 것과 동일한 토큰 값

## 5. 복원 절차
### A. PostgreSQL DB 복원
1. Cloudflare R2 대시보드(또는 `aws s3 cp --endpoint-url ...`)에서 대상 `db/YYYY-MM-DD_HHMMSS.dump` 파일을 내려받습니다.
2. 복원 대상 DB에 아래 명령을 실행합니다:
   ```bash
   pg_restore --clean --if-exists --no-owner --no-privileges \
     -d "$TARGET_DATABASE_URL" YYYY-MM-DD_HHMMSS.dump
   ```

### B. 사진 볼륨(`/data/uploads`) 복원
1. R2에서 대상 `uploads/YYYY-MM-DD_HHMMSS.tar.gz`를 내려받습니다.
2. 무결성 확인:
   ```bash
   tar -tzf YYYY-MM-DD_HHMMSS.tar.gz | head
   ```
3. 컨테이너의 `UPLOAD_DIR`(`/data/uploads`)에 압축을 풀어 `posts/`, `messages/`를 복원합니다:
   ```bash
   tar -xzf YYYY-MM-DD_HHMMSS.tar.gz -C /data/uploads
   ```

## 6. 로컬 임시 PostgreSQL 복원 테스트 방법
운영 DB를 건드리지 않고 백업 파일이 정상 복원되는지 검증하는 방법:
```bash
docker run --rm -d --name pg-restore-test \
  -e POSTGRES_PASSWORD=test -p 55432:5432 postgres:18

pg_restore --clean --if-exists --no-owner --no-privileges \
  -d "postgresql://postgres:test@127.0.0.1:55432/postgres" db_backup.dump

psql "postgresql://postgres:test@127.0.0.1:55432/postgres" \
  -c "\dt" -c "SELECT count(*) AS posts FROM posts;" -c "SELECT count(*) AS schools FROM schools;"

docker stop pg-restore-test
```
