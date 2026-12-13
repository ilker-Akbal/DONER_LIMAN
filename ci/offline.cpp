
 
// Only compiled into the simulator test harness. Restrict this process,
// never the runner, the device or any system service. No outbound test traffic.
#include <dlfcn.h>
#include <stdlib.h>
#include <sys/socket.h>
#include <netinet/in.h>
#include <unistd.h>
#include <errno.h>
__attribute__((constructor)) static void doner_offline_test() {
    if (!getenv("DONER_QA")) return;
    typedef int (*Init)(const char *, unsigned long long, char **);
    Init init = (Init)dlsym(RTLD_DEFAULT, "sandbox_init");
    if (!init || init("(version 1)(allow default)(deny network-outbound (remote ip \"*:*\"))",0,nullptr)) return;
    // A UDP connect only sets the socket peer. No packets are sent.
    int fd=socket(AF_INET,SOCK_DGRAM,0);
    if(fd<0) return;
    struct sockaddr_in peer={};
    peer.sin_len=sizeof(peer); peer.sin_family=AF_INET;
    peer.sin_port=htons(9); peer.sin_addr.s_addr=htonl(INADDR_LOOPBACK);
    int rc=connect(fd,(const struct sockaddr *)&peer,sizeof(peer));
    int err=errno;
    close(fd);
    if(rc<0 && (err==EPERM || err==EACCES)) setenv("DONER_OFFLINE","denied",1);
}
