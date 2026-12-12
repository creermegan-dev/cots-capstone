/** No credentials are retained or logged here. A failed/uncertain native
 * response NEVER releases the reissue fence or commits a new issuance. */
export interface ReissueBackend {
  begin(): Promise<string>;
  replace(): Promise<void>;
  register(fence: string): Promise<string>;
}

export class IssuanceError extends Error {
  constructor(readonly stage: "begin" | "replace" | "register") {
    super(
      "Credential issuance could not be confirmed. Account remains restricted.",
    );
  }
}

export async function reissueCredentials(
  backend: ReissueBackend,
): Promise<string> {
  let fence: string;
  try {
    fence = await backend.begin();
    if (!/^[0-9a-f-]{36}$/i.test(fence)) throw new Error("Invalid fence");
  } catch {
    throw new IssuanceError("begin");
  }
  try {
    await backend.replace();
  } catch {
    throw new IssuanceError("replace");
  }
  try {
    const expires = await backend.register(fence);
    if (!Number.isFinite(Date.parse(expires))) {
      throw new Error("Invalid expiry");
    }
    return expires;
  } catch {
    throw new IssuanceError("register");
  }
}
