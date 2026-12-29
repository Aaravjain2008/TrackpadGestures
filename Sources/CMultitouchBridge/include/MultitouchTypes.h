#ifndef MULTITOUCH_TYPES_H
#define MULTITOUCH_TYPES_H

#include <stdint.h>
#include <stdbool.h>

typedef const void *MTDeviceRef;

typedef struct {
    float x;
    float y;
} MTPoint;

typedef struct {
    MTPoint position;
    MTPoint velocity;
} MTVector;

/*
 * Private MultitouchSupport.framework touch frame element (96 bytes on 64-bit macOS).
 * Normalized coordinates: x in [0, 1] left-to-right, y in [0, 1] bottom-to-top.
 * States: 0=NotTracking, 1=StartInRange, 2=HoverInRange, 3=MakeTouch,
 *         4=Touching, 5=BreakTouch, 6=LingerInRange, 7=OutOfRange.
 */
typedef struct {
    int32_t  frame;
    double   timestamp;
    int32_t  identifier;
    int32_t  state;
    int32_t  fingerID;
    int32_t  handID;
    MTVector normalizedVector;
    float    size;
    int32_t  unknown1;
    float    angle;
    float    majorAxis;
    float    minorAxis;
    MTVector absoluteVector;
    int32_t  unknown2[2];
    float    zDensity;
} MTTouch;

typedef int32_t (*MTContactCallbackFunction)(
    MTDeviceRef device,
    const MTTouch *touches,
    int32_t numTouches,
    double timestamp,
    int32_t frame
);

#endif /* MULTITOUCH_TYPES_H */
