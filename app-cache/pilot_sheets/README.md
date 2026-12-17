# Google Sheet writer (FastAPI + Apps Script)

This writes rows to a Google Sheet through Apps Script's built-in
`SpreadsheetApp`; it does not use the Google Sheets API. The script runs as its
Google account owner, so no service account is needed for this method.

## One-time Google setup

1. Sign in to the Google account that should own the pilot sheet and create a
   spreadsheet named **Century Decor Studio Pilot Usage**.
2. Copy the spreadsheet ID from its URL (the text between `/d/` and `/edit`).
3. In that account, open [script.google.com](https://script.google.com), create
   a project, and paste `apps_script.gs` into its editor.
4. In **Project Settings → Script Properties**, add:
   - `PILOT_SHEET_ID`: the spreadsheet ID
   - `PILOT_SHEET_SHARED_SECRET`: a long random secret shared with FastAPI
5. Choose **Deploy → New deployment → Web app**. Execute as **Me**. Restrict
   access to the narrowest audience that can reach your FastAPI host. If the
   deployment requires public access for server-to-server calls, the shared
   secret is mandatory and the deployment URL must remain private.
6. Copy the deployed web app URL. Re-deploy a new version after changing the
   script.

## Run the FastAPI writer

```sh
cd pilot_sheets
python -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
export PILOT_APPS_SCRIPT_URL='your-deployed-web-app-url'
export PILOT_SHEET_SHARED_SECRET='the-same-long-random-secret'
uvicorn main:app --host 0.0.0.0 --port 8000
```

Keep both environment values in the backend's secret manager in deployment.
Do not put them in Flutter or commit them to source control.

Send a row from a trusted server process:

```sh
curl -X POST http://localhost:8000/pilot/usage \
  -H 'Content-Type: application/json' \
  -H 'X-Pilot-Secret: the-same-long-random-secret' \
  -d '{"user_id":"firebase-uid","month":"2026-12","apply_count":1,"coins_used":1,"status":"success","request_id":"unique-request-id"}'
```

The sheet's `Usage` tab is created automatically with headers. Protect this
endpoint behind your authenticated app backend: the shared secret is a basic
server-to-server guard, not a substitute for Firebase ID-token verification.
Use a unique request ID and deduplicate requests if clients may retry, since
the current append operation intentionally records each accepted call.
