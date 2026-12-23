/* Nitrogen launcher (Linux). Loads Gecko's libxul at runtime through
 * GetBootstrap, then starts it with XRE_main. This is how Firefox's own
 * launcher works, so the program does not link libxul directly. */

#include "BinaryPath.h"
#include "mozilla/Bootstrap.h"
#include "mozilla/UniquePtrExtensions.h"
#include "application.ini.h"
#include "nsXULAppAPI.h"

#include <stdio.h>

int main(int argc, char* argv[]) {
  mozilla::UniqueFreePtr<char> exePath = mozilla::BinaryPath::Get();
  if (!exePath) {
    fprintf(stderr, "Couldn't find the application directory.\n");
    return 1;
  }

  auto bootstrapResult = mozilla::GetBootstrap(
      exePath.get(), mozilla::LibLoadingStrategy::ReadAhead);
  if (bootstrapResult.isErr()) {
    fprintf(stderr, "Couldn't load Gecko.\n");
    return 1;
  }
  mozilla::Bootstrap::UniquePtr bootstrap = bootstrapResult.unwrap();

  bootstrap->NS_LogInit();
  mozilla::BootstrapConfig config;
  config.appData = &sAppData;
  int rv = bootstrap->XRE_main(argc, argv, config);
  bootstrap->NS_LogTerm();
  return rv;
}
