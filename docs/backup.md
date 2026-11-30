# 운영 DB 및 사진 볼륨 백업·복원 가이드

## 1. 백업 구조 (카드 등록 불필요 · GitHub Actions Artifacts)
- **DB 외부 공개 없음**: `DATABASE_PUBLIC_URL`을 사용하지 않고, Railway 앱 컨테이너 내부에서 `DATABASE_URL`로 `pg_dump`를 실행합니다.
- **PostgreSQL 버전 일치**: 운영 DB(PostgreSQL 18.x)와 맞추기 위해 `Dockerfile`에 `postgresql-client-18`을 설치합니다.
- **백업 실행 흐름**:
  1. GitHub Actions(`.github/workflows/backup.yml`)가 `POST /internal/backup` 호출 (`X-Backup-Token` 헤더, `hmac.compare_digest` 검증).
  2. 앱이 즉시 `202 Accepted`를 반환하고 백그라운드 스레드에서 잠금(`threading.Lock`)으로 동시 실행을 막으며 백업 파일 생성:
     - DB: `pg_dump --format=custom --compress=9 --no-owner --no-privileges` → `db-YYYY-MM-DD_HHMMSS.dump`
     - 사진(`include_uploads=true`일 때): `UPLOAD_DIR` 아래 `posts/`, `messages/`만 `tar.gz` 압축(`pending/` 제외) → `uploads-YYYY-MM-DD_HHMMSS.tar.gz`
  3. GitHub Actions가 `GET /internal/backup/status`를 5초 간격으로 폴링해 `succeeded`/`failed`를 확인합니다.
  4. 성공 시 `GET /internal/backup/download/db` (및 `uploads`)로 내려받아 **GitHub Actions Artifacts**에 저장하고, `DELETE /internal/backup/files`로 서버 임시 파일을 즉시 삭제합니다.

## 2. 보관 정책 (자동 만료)
- **DB**: 매일 새벽 04:00 KST 백업, **30일 보관** (`retention-days: 30`)
- **사진**: 매주 일요일 새벽 04:00 KST 백업(수동 실행 시 기본 포함), **28일(4주) 보관** (`retention-days: 28`)

## 3. 60일 비활성 및 실패 알림 대비 (외부 서비스 추가 없음)
- **실패 즉시 알림**: GitHub 계정 설정(`Settings → Notifications → Actions`)에서 `Email` 알림을 켜 두면, 백업 실패 시 GitHub가 즉시 이메일을 보냅니다.
- **60일 커밋 비활성 대비**: GitHub Actions는 60일간 커밋이 없으면 `schedule` 트리거를 자동 일시 중지하고 저장소 소유자에게 이메일을 보냅니다. 메일 수신 시 Actions 탭에서 **Enable workflow**를 클릭해 재활성화합니다.

## 4. 필요한 환경 변수 (총 2개)
- **Railway (`campus-books` 서비스 Variables)**: `BACKUP_TOKEN` (32자 이상 랜덤 시크릿)
- **GitHub Repository Secrets (`Settings → Secrets and variables → Actions`)**:
  - `APP_URL`: `https://campus-books.up.railway.app`
  - `BACKUP_TOKEN`: Railway에 넣은 것과 동일한 값

## 5. 복원 절차
### A. 백업 파일 내려받기
- GitHub 저장소 → **Actions** → `Daily Production Backup` → 원하는 실행 선택 → 하단 **Artifacts**에서 `db-*.dump.zip` 또는 `uploads-*.tar.gz.zip`을 내려받아 압축 해제합니다.
- *(회원 정보가 포함되므로 절대 git에 커밋하지 마세요. 임시 저장 시 `.gitignore`에 포함된 `data/raw/`를 사용합니다.)*

### B. PostgreSQL DB 복원
```bash
pg_restore --clean --if-exists --no-owner --no-privileges \
  -d "$TARGET_DATABASE_URL" db-YYYY-MM-DD_HHMMSS.dump
```

### C. 사진 볼륨(`/data/uploads`) 복원
```bash
tar -tzf uploads-YYYY-MM-DD_HHMMSS.tar.gz | head
tar -xzf uploads-YYYY-MM-DD_HHMMSS.tar.gz -C /data/uploads
```

## 6. Windows 설치 없는 임시 PostgreSQL 18 복원 테스트 (EnterpriseDB 공식 zip)
1. EnterpriseDB 공식 사이트(`https://www.enterprisedb.com/download-postgresql-binaries`)에서 `postgresql-18.x-windows-x64-binaries.zip`을 받아 프로젝트 밖 임시 폴더(`C:\Users\san07\pg18-temp`)에 압축 해제합니다.
2. 서비스 등록·PATH 변경·관리자 권한 없이 포트 `5433`으로 임시 DB를 띄워 복원 검증:
   ```powershell
   $PG = "C:\Users\san07\pg18-temp\pgsql\bin"
   $DATA = "C:\Users\san07\pg18-temp\data"
   & "$PG\initdb.exe" -D $DATA -U postgres -A trust --encoding=UTF8 --no-locale
   & "$PG\pg_ctl.exe" -D $DATA -o "-p 5433" -l "C:\Users\san07\pg18-temp\pg.log" start
   & "$PG\pg_restore.exe" --clean --if-exists --no-owner --no-privileges -d "postgresql://postgres@127.0.0.1:5433/postgres" data\raw\db-backup.dump
   & "$PG\psql.exe" "postgresql://postgres@127.0.0.1:5433/postgres" -c "\dt" -c "SELECT count(*) AS posts FROM posts;" -c "SELECT count(*) AS users FROM users;" -c "SELECT count(*) AS schools FROM schools;" -c "SELECT count(*) AS departments FROM departments;"
   & "$PG\pg_ctl.exe" -D $DATA stop
   ```
3. 검증이 끝나면 `C:\Users\san07\pg18-temp`, zip 파일, `data\raw\`의 덤프 파일을 모두 삭제합니다.
