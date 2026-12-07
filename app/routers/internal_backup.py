from typing import Annotated, Literal

from fastapi import APIRouter, Body, Header, Request, Response, status
from fastapi.responses import FileResponse

from app.core.client_ip import client_ip
from app.core.config import get_settings
from app.core.exceptions import AuthenticationError
from app.schemas.backup import BackupStatusResponse, BackupTriggerRequest
from app.services import action_rate_limit, backup_service

# 운영 백업 전용 내부 라우터. 공개 Swagger 문서에는 노출하지 않는다.
router = APIRouter(prefix="/internal/backup", tags=["internal"], include_in_schema=False)


def _verify_or_limit(request: Request, provided: str | None, expected: str | None) -> None:
    try:
        backup_service.verify_backup_token(provided, expected)
    except AuthenticationError:
        action_rate_limit.check_backup_auth_failure(client_ip(request))
        raise


@router.post("", response_model=BackupStatusResponse, status_code=status.HTTP_202_ACCEPTED)
def trigger_backup(
    request: Request,
    x_backup_token: Annotated[str | None, Header(alias="X-Backup-Token")] = None,
    data: Annotated[BackupTriggerRequest | None, Body()] = None,
) -> BackupStatusResponse:
    settings = get_settings()
    _verify_or_limit(request, x_backup_token, settings.BACKUP_TOKEN)
    include_uploads = data.include_uploads if data is not None else False
    return BackupStatusResponse(**backup_service.start_backup(settings, include_uploads=include_uploads))


@router.get("/status", response_model=BackupStatusResponse)
def read_backup_status(
    request: Request,
    x_backup_token: Annotated[str | None, Header(alias="X-Backup-Token")] = None,
) -> BackupStatusResponse:
    settings = get_settings()
    _verify_or_limit(request, x_backup_token, settings.BACKUP_TOKEN)
    return BackupStatusResponse(**backup_service.get_status())


@router.get("/download/{kind}")
def download_backup_file(
    kind: Literal["db", "uploads"],
    request: Request,
    x_backup_token: Annotated[str | None, Header(alias="X-Backup-Token")] = None,
) -> FileResponse:
    settings = get_settings()
    _verify_or_limit(request, x_backup_token, settings.BACKUP_TOKEN)
    path, filename = backup_service.get_download_path(kind)
    return FileResponse(path=path, filename=filename, media_type="application/octet-stream")


@router.delete("/files", status_code=status.HTTP_204_NO_CONTENT, response_class=Response)
def cleanup_backup_files(
    request: Request,
    x_backup_token: Annotated[str | None, Header(alias="X-Backup-Token")] = None,
) -> None:
    settings = get_settings()
    _verify_or_limit(request, x_backup_token, settings.BACKUP_TOKEN)
    backup_service.cleanup_files()
