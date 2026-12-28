
import ctypes,ctypes.util,os,subprocess,time
g=ctypes.CDLL(ctypes.util.find_library("ApplicationServices"))
g.CGEventCreateKeyboardEvent.restype=ctypes.c_void_p
g.CGEventCreateKeyboardEvent.argtypes=[ctypes.c_void_p,ctypes.c_uint16,ctypes.c_bool]
g.CGEventPost.argtypes=[ctypes.c_uint32,ctypes.c_void_p]
def press(k):
    for down in (True,False): g.CGEventPost(0,g.CGEventCreateKeyboardEvent(None,k,down)); time.sleep(.05)
os.makedirs("shots",exist_ok=True)
end=time.time()+400
while time.time()<end:
    if os.path.exists("/tmp/panel-key"):
        what=open("/tmp/panel-key").read(); os.rename("/tmp/panel-key","/tmp/panel-was-"+what+str(time.time()))
        time.sleep(5); subprocess.run(["screencapture","-x","shots/real-%s-before.png"%what])
        for k in {"escape":[53],"return":[36],"letters":[23,7,8]}[what]: press(k); time.sleep(.3)
        time.sleep(3); subprocess.run(["screencapture","-x","shots/real-%s-after.png"%what])
    time.sleep(.3)
