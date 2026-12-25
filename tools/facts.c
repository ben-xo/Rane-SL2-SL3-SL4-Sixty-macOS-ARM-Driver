/* tools/facts.c — the Sixty-series mixers' facts for the shell tools, from plugin/SixtyModels.h (tools/facts.inc.c says
   which): make facts writes tools/facts.sh with it. */
#include "SixtyModels.h"
#define FACTS_VID    SIXTY_VID
#define FACTS_MODELS "plugin/SixtyModels.h"
#include "facts.inc.c"

int main(void) { return facts_print(stdout, kRaneModels, RANE_NMODELS, FACTS_VID, FACTS_MODELS); }
