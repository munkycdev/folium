import ctypes,ctypes.util,time,sys
g=ctypes.CDLL(ctypes.util.find_library("ApplicationServices"))
g.CGEventCreateKeyboardEvent.restype=ctypes.c_void_p
g.CGEventCreateKeyboardEvent.argtypes=[ctypes.c_void_p,ctypes.c_uint16,ctypes.c_bool]
g.CGEventPost.argtypes=[ctypes.c_uint32,ctypes.c_void_p]
for d in (True,False): g.CGEventPost(0,g.CGEventCreateKeyboardEvent(None,int(sys.argv[1]),d)); time.sleep(.05)
