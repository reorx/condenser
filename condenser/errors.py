"""Stable error codes alongside the original API detail and status."""

from fastapi import HTTPException


class APIError(HTTPException):
    def __init__(self, status: int, code: str, detail: str, headers: dict[str, str] | None = None):
        super().__init__(status_code=status, detail=detail, headers=headers)
        self.code = code


def api_error(status: int, code: str, detail: str, headers: dict[str, str] | None = None) -> APIError:
    return APIError(status, code, detail, headers)
