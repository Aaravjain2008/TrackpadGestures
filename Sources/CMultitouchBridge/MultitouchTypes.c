#include "MultitouchTypes.h"

_Static_assert(sizeof(MTPoint) == 8, "MTPoint must be 8 bytes");
_Static_assert(sizeof(MTVector) == 16, "MTVector must be 16 bytes");
_Static_assert(sizeof(MTTouch) == 96, "MTTouch must be 96 bytes on 64-bit macOS");
