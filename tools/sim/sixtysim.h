// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * sixtysim.h — how sixtysim reaches the debug driver's simulator. The tool uses CoreAudio and the plug-in object's
 * 'sixS'; make simtest (tools/tests/simtest.m) runs the same commands and scripts against the driver's own source
 * in its process, with a stand-in host, through a transport of its own.
 */
#ifndef SIXTY_SIXTYSIM_H
#define SIXTY_SIXTYSIM_H
#import <Foundation/Foundation.h>

typedef enum { SIXTYSIM_FOUND, SIXTYSIM_NO_DRIVER, SIXTYSIM_RELEASE_DRIVER } SixtysimFound;

typedef struct {
    SixtysimFound (*find)(void);          /* the driver, and whether it has the simulator */
    NSDictionary *(*get)(void);           /* 'sixS' read: the simulator's state, or nil */
    OSStatus (*set)(NSDictionary *cmd);   /* 'sixS' written: one command */
    NSData *(*sixq)(void);                /* the device's 'sixq' read: this process's reports since its last read,
                                             64 bytes each; nil if no device is listed */
} SixtysimTransport;

/* Use t in place of CoreAudio (NULL: CoreAudio again). */
void sixtysim_set_transport(const SixtysimTransport *t);

/* One sixtysim command line, as the tool's arguments after its name: its exit status (0, 1 failed, 2 bad
   arguments). "script FILE" runs a script of them. */
int sixtysim_command(int argc, const char *argv[]);

#endif
