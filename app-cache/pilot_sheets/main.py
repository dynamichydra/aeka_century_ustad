"""FastAPI endpoint that forwards pilot usage rows to a Google Apps Script web app.

The Apps Script uses SpreadsheetApp, so this integration does not call the
Google Sheets API and does not require a service-account key.
"""

import os
import secrets
from datetime import datetime, timezone
from typing import Literal

import httpx
from fastapi import FastAPI, Header, HTTPException
from pydantic import BaseModel, Field


app = FastAPI(title="Century Decor Studio pilot sheet writer")
SCRIPT_URL = os.environ["PILOT_APPS_SCRIPT_URL"]
SHARED_SECRET = os.environ["PILOT_SHEET_SHARED_SECRET"]


class UsageRow(BaseModel):
    user_id: str = Field(min_length=1, max_length=160)
    month: str = Field(pattern=r"^\d{4}-(0[1-9]|1[0-2])$")
    apply_count: int = Field(ge=0, le=15)
    coins_used: int = Field(ge=0, le=15)
    status: Literal["success", "failed", "blocked"]
    request_id: str = Field(min_length=1, max_length=160)


@app.get("/health")
def health():
    return {"ok": True}


@app.post("/pilot/usage")
async def append_usage(
    event: UsageRow,
    x_pilot_secret: str = Header(default=""),
):
    if not secrets.compare_digest(x_pilot_secret, SHARED_SECRET):
        raise HTTPException(status_code=401, detail="Unauthorized")

    payload = {
        "secret": SHARED_SECRET,
        "row": [
            datetime.now(timezone.utc).isoformat(),
            event.user_id,
            event.month,
            event.apply_count,
            event.coins_used,
            event.status,
            event.request_id,
        ],
    }
    try:
        async with httpx.AsyncClient(timeout=15) as client:
            response = await client.post(SCRIPT_URL, json=payload)
            response.raise_for_status()
            result = response.json()
    except (httpx.HTTPError, ValueError) as exc:
        raise HTTPException(status_code=502, detail="Sheet update failed") from exc

    if not result.get("ok"):
        raise HTTPException(status_code=502, detail="Sheet update failed")
    return {"ok": True}
