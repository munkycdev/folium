
import ctypes,ctypes.util,os,subprocess,time
g=ctypes.CDLL(ctypes.util.find_library("ApplicationServices"))
g.CGEventCreateKeyboardEvent.restype=ctypes.c_void_p
g.CGEventCreateKeyboardEvent.argtypes=[ctypes.c_void_p,ctypes.c_uint16,ctypes.c_bool]
g.CGEventPost.argtypes=[ctypes.c_uint32,ctypes.c_void_p]
def press(k):
    for down in (True,False): g.CGEventPost(0,g.CGEventCreateKeyboardEvent(None,k,down)); time.sleep(.05)
def shot(n): subprocess.run(["screencapture","-x","-t","jpg","shots/%s-%s.jpg"%(open("/tmp/kind").read().strip(),n)])
while True:
    if os.path.exists("/tmp/panel-key"):
        os.remove("/tmp/panel-key")
        for t in (2,8,16): time.sleep(t if t==2 else 7); shot(t)
        time.sleep(3); press(36); time.sleep(3); shot("after")
    time.sleep(.3)
