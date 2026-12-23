# psMusicSoundPunchier
A powershell and ffmpeg script that reads the entire flac/mp3 list of files in a path and converts into mp3 files such as they sound a bit more similar (remastered in a sense) to internet's remastered songs.  
 Some specs used:
 
    $Fx         = "bass=g=3.5:f=90:w=0.7,extrastereo=m=1.15" -- bass enhancer
    
    $TargetLufs = -14 -- LUFS upper level
    
    $TruePeakDb = -1.5 -- compression peak
    
    $Mp3Quality = 0 -- high wuality sound
    
