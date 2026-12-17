const SHEET_NAME = "Usage";
const HEADERS = [
  "Timestamp (UTC)", "User ID", "Month", "Apply Count",
  "Coins Used", "Status", "Request ID"
];

function doPost(e) {
  const properties = PropertiesService.getScriptProperties();
  const expectedSecret = properties.getProperty("PILOT_SHEET_SHARED_SECRET");
  const spreadsheetId = properties.getProperty("PILOT_SHEET_ID");

  try {
    const data = JSON.parse(e.postData.contents);
    if (!expectedSecret || data.secret !== expectedSecret) {
      return json({ ok: false, error: "unauthorized" });
    }
    if (!spreadsheetId || !Array.isArray(data.row) || data.row.length !== HEADERS.length) {
      return json({ ok: false, error: "invalid_configuration_or_row" });
    }

    const spreadsheet = SpreadsheetApp.openById(spreadsheetId);
    let sheet = spreadsheet.getSheetByName(SHEET_NAME);
    if (!sheet) sheet = spreadsheet.insertSheet(SHEET_NAME);
    if (sheet.getLastRow() === 0) sheet.appendRow(HEADERS);
    sheet.appendRow(data.row);
    return json({ ok: true });
  } catch (error) {
    return json({ ok: false, error: "write_failed" });
  }
}

function json(value) {
  return ContentService.createTextOutput(JSON.stringify(value))
    .setMimeType(ContentService.MimeType.JSON);
}
