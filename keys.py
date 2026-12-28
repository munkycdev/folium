
import ctypes,ctypes.util,os,subprocess,time
g=ctypes.CDLL(ctypes.util.find_library("ApplicationServices"))
g.CGEventCreateKeyboardEvent.restype=ctypes.c_void_p
g.CGEventCreateKeyboardEvent.argtypes=[ctypes.c_void_p,ctypes.c_uint16,ctypes.c_bool]
g.CGEventPost.argtypes=[ctypes.c_uint32,ctypes.c_void_p]
def press(k):
    for down in (True,False): g.CGEventPost(0,g.CGEventCreateKeyboardEvent(None,k,down)); time.sleep(.05)
def shot(n): subprocess.run(["screencapture","-x","-t","jpg","shots/"+n+".jpg"])
while True:
    if os.path.exists("/tmp/panel-key"):
        w=open("/tmp/panel-key").read(); os.remove("/tmp/panel-key"); time.sleep(.5)
        shot(w+"-1"); press({"return":36,"escape":53}[w]); time.sleep(3); shot(w+"-2")
    time.sleep(.3)
