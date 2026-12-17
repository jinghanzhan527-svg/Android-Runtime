#!/usr/bin/env python3
"""Original tiny AArch64 arithmetic/UART regression; not an Android image."""
import pathlib,struct,sys
def guest(hold):
    entry=0x40080000;code=[]
    def emit(word): code.append(word)
    def movw(register,value):emit(0x52800000|(value<<5)|register)
    def serial(text):
        for ch in text.encode("ascii"):movw(0,ch);emit(0xb9000020)
    def finish(wait):
        if not wait:
            emit(0xd2800100);emit(0xf2b08000);emit(0xd4000002)
        emit(0xd503205f);emit(0x14000000)
    emit(0xd2a12001);movw(0,0x301);emit(0xb9003020)
    movw(2,19);emit(0x11000000|(23<<10)|(2<<5)|2)
    emit(0x7100001f|(42<<10)|(2<<5));branch=len(code);emit(0)
    serial("RUNTIME_ARM64_TCI_OK\n");finish(hold)
    fail=len(code);serial("RUNTIME_ARM64_TCI_FAIL\n");finish(False)
    code[branch]=0x54000001|(((fail-branch)&0x7ffff)<<5)
    raw=struct.pack("<"+"I"*len(code),*code)
    ident=b"\x7fELF"+bytes([2,1,1,0])+bytes(8)
    hdr=struct.pack("<16sHHIQQQIHHHHHH",ident,2,183,1,entry,64,0,0,64,56,1,0,0,0)
    ph=struct.pack("<IIQQQQQQ",1,5,4096,entry,entry,len(raw),len(raw),4096)
    return hdr+ph+bytes(4096-len(hdr)-len(ph))+raw
if __name__=="__main__":
    dest=pathlib.Path(sys.argv[1]);dest.mkdir(parents=True,exist_ok=True)
    (dest/"validation-hold.elf").write_bytes(guest(True))
    (dest/"validation-exit.elf").write_bytes(guest(False))
