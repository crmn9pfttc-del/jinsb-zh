// Inject.h - bootstrap of the SpringBoard call channel (Inject.m)
#import <Foundation/Foundation.h>
#include <mach/mach.h>
#include "Pump.h"

int inject_bootstrap(void);                 // run inside kernel_run (kernel read/write alive); 0 = pumps ready, 2 = target threads armed
int inject_local(void);
void inject_set_target(NSString *processName, NSString *bundleID, NSArray<NSString *> *debDylibPaths);  // 界面选目标；nil = SpringBoard
extern int g_inj_local;
uint64_t inj_sign(int op, uint64_t value, uint64_t modifier);   // 1 = pacia, 2 = pacib, 3 = pacda with SpringBoard's keys

extern Pump g_pumpA, g_pumpB;               // calls on SpringBoard's main thread / on a background queue
extern mach_port_t g_inj_excport;           // receives EXC_BAD_ACCESS of SpringBoard's main thread (EXCEPTION_DEFAULT)
extern uint64_t g_inj_excname;              // name, inside SpringBoard, of its own exception port for the main thread
extern uint64_t g_inj_main_thread_port;     // name of the main thread's port inside SpringBoard
extern uint64_t g_inj_sbpid; extern int g_inj_ready;
