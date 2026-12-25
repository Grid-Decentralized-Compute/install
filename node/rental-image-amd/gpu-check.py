#!/usr/bin/python3 -I
# flake8: noqa
# Does a small sum on every AMD card this container was given, and prints a line for each: its PCI address, then "ok",
# or "busy" when other programs hold its memory. The node runs this before it lists a machine, because a card can be
# there and still not work with AMD's compute software. Leaves with an error, and one line about it, if a sum fails.
import ctypes as C
import os
import sys
import threading

COUNT = 1 << 18  # numbers in the sum: 1 MB of the card's memory
ROOM = 512 << 20  # what has to be free on the card for it, with all that AMD's software wants for itself
PATIENCE = 120  # seconds, after which a card that does not answer counts as broken
NO_CARD = 100  # the error AMD's runtime gives for it

# Compiled here for the chip that is present, so this works for every card that AMD's software supports.
PROGRAM = b"""
extern "C" __global__ void step(unsigned int* numbers, int count) {
  int i = blockIdx.x * blockDim.x + threadIdx.x;
  if (i < count) numbers[i] = numbers[i] * 3u + 7u;
}
"""
place = "AMD's driver"  # what is being waited for, for the messages


def stop(reason):
    print(f"gpu-check: {reason}", file=sys.stderr, flush=True)
    os._exit(1)  # without waiting for a card that hangs


def load(name):
    try:
        return C.CDLL(name)
    except OSError as error:
        stop(error)


def call(library, name, *arguments):
    error = getattr(library, name)(*arguments)
    if error != 0:
        stop(f"{name} failed with error {error} on {place}")


def small_sum():
    """Has the chosen card work out 3 * i + 7 for many numbers. True if every result is right."""
    program, size = C.c_void_p(), C.c_size_t()
    call(rtc, "hiprtcCreateProgram", C.byref(program), PROGRAM, b"step.cu", 0, None, None)
    call(rtc, "hiprtcCompileProgram", program, 0, None)
    call(rtc, "hiprtcGetCodeSize", program, C.byref(size))
    code = C.create_string_buffer(size.value)
    call(rtc, "hiprtcGetCode", program, code)
    module, step, memory = C.c_void_p(), C.c_void_p(), C.c_void_p()
    call(hip, "hipModuleLoadData", C.byref(module), code)
    call(hip, "hipModuleGetFunction", C.byref(step), module, b"step")

    numbers, count = (C.c_uint32 * COUNT)(*range(COUNT)), C.c_int(COUNT)
    length = C.c_size_t(C.sizeof(numbers))
    call(hip, "hipMalloc", C.byref(memory), length)
    call(hip, "hipMemcpyHtoD", memory, numbers, length)
    arguments = (C.c_void_p * 2)(C.addressof(memory), C.addressof(count))
    call(hip, "hipModuleLaunchKernel", step, COUNT // 256, 1, 1, 256, 1, 1, 0, None, arguments, None)
    call(hip, "hipDeviceSynchronize")
    call(hip, "hipMemcpyDtoH", numbers, memory, length)
    return all(number == 3 * i + 7 for i, number in enumerate(numbers))


timer = threading.Timer(PATIENCE, lambda: stop(f"no answer within {PATIENCE} seconds from {place}"))
timer.daemon = True
timer.start()
os.environ["AMD_COMGR_CACHE"] = "0"  # the compiler has nothing to keep, and no home to keep it in
hip, rtc = load("libamdhip64.so.7"), load("libhiprtc.so.7")

cards = C.c_int()
error = hip.hipGetDeviceCount(C.byref(cards))
if error == NO_CARD or (error == 0 and cards.value == 0):
    stop("no AMD card can be used here")
if error != 0:
    stop(f"AMD's runtime did not start, error {error}")
for card in range(cards.value):
    address, free, total = C.create_string_buffer(64), C.c_size_t(), C.c_size_t()
    call(hip, "hipSetDevice", card)
    call(hip, "hipDeviceGetPCIBusId", address, 64, card)
    place = address.value.decode()
    # During a rental, the renter's programs may fill the card. Old kernels do not say how much is free: then the sum tells.
    if hip.hipMemGetInfo(C.byref(free), C.byref(total)) == 0 and free.value < ROOM:
        print(place, "busy", flush=True)
    elif small_sum():
        print(place, "ok", flush=True)
    else:
        stop(f"{place} got the sum wrong")
os._exit(0)  # every card has answered, so trouble while AMD's libraries clean up after themselves does not count
