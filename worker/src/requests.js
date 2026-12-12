// What the Durable Object's routes share: turning a request away with a status, and reading a JSON
// body with a size cap, so an oversized upload is cut off before it is held in memory whole.

export class RequestError extends Error {
  constructor(status, message) {
    super(message);
    this.status = status;
  }
}

export async function readJsonBody(request, maxBytes, tooLargeStatus = 413) {
  const text = await readCappedText(request.body, maxBytes, tooLargeStatus);
  try {
    return JSON.parse(text);
  } catch {
    throw new RequestError(400, "Body is not JSON");
  }
}

async function readCappedText(stream, maxBytes, tooLargeStatus) {
  if (!stream) return "";
  const reader = stream.getReader();
  const parts = [];
  let size = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    size += value.byteLength;
    if (size > maxBytes) {
      await reader.cancel();
      throw new RequestError(tooLargeStatus, "Body too large");
    }
    parts.push(value);
  }
  const bytes = new Uint8Array(size);
  parts.reduce((offset, part) => (bytes.set(part, offset), offset + part.byteLength), 0);
  return new TextDecoder().decode(bytes);
}
