#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <wincred.h>
#include <cstring>

// Return the Win32 status within the same native invocation. Never let a
// Dart/FFI transition intervene between a failing API and GetLastError().
static DWORD failure_status() noexcept {
  const DWORD error = GetLastError();
  return error == ERROR_SUCCESS ? ERROR_GEN_FAILURE : error;
}

extern "C" __declspec(dllexport) DWORD hr_vault_read(
    const wchar_t* target, BYTE* buffer, DWORD capacity, DWORD* size) noexcept {
  if (!target || !buffer || !size) return ERROR_INVALID_PARAMETER;
  *size = 0;
  PCREDENTIALW credential = nullptr;
  if (!CredReadW(target, CRED_TYPE_GENERIC, 0, &credential)) {
    return failure_status();
  }
  DWORD status = ERROR_SUCCESS;
  if (!credential) return ERROR_INVALID_DATA;
  if (!credential->CredentialBlob || !credential->CredentialBlobSize ||
      credential->CredentialBlobSize > CRED_MAX_CREDENTIAL_BLOB_SIZE) {
    status = ERROR_INVALID_DATA;
  } else if (credential->CredentialBlobSize > capacity) {
    status = ERROR_INSUFFICIENT_BUFFER;
  } else {
    *size = credential->CredentialBlobSize;
    std::memcpy(buffer, credential->CredentialBlob, *size);
  }
  if (credential->CredentialBlob &&
      credential->CredentialBlobSize <= CRED_MAX_CREDENTIAL_BLOB_SIZE) {
    SecureZeroMemory(credential->CredentialBlob, credential->CredentialBlobSize);
  }
  CredFree(credential);
  return status;
}

extern "C" __declspec(dllexport) DWORD hr_vault_write(
    const wchar_t* target, BYTE* buffer, DWORD size) noexcept {
  if (!target || !buffer || !size || size > CRED_MAX_CREDENTIAL_BLOB_SIZE) {
    return ERROR_INVALID_PARAMETER;
  }
  wchar_t username[] = L"Ali Baba HR DEV";
  CREDENTIALW credential{};
  credential.Type = CRED_TYPE_GENERIC;
  credential.TargetName = const_cast<wchar_t*>(target);
  credential.CredentialBlobSize = size;
  credential.CredentialBlob = buffer;
  credential.Persist = CRED_PERSIST_LOCAL_MACHINE;
  credential.UserName = username;
  if (!CredWriteW(&credential, 0)) return failure_status();
  return ERROR_SUCCESS;
}

extern "C" __declspec(dllexport) DWORD hr_vault_clear(
    const wchar_t* target) noexcept {
  if (!target) return ERROR_INVALID_PARAMETER;
  if (!CredDeleteW(target, CRED_TYPE_GENERIC, 0)) return failure_status();
  return ERROR_SUCCESS;
}
