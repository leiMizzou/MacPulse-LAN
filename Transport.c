#include "Transport.h"
#include <curl/curl.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static pthread_once_t once = PTHREAD_ONCE_INIT;
static void setup(void) { curl_global_init(CURL_GLOBAL_DEFAULT); }
static size_t receive(void *bytes, size_t size, size_t count, void *state) {
    const size_t limit = 4 * 1024 * 1024;
    struct PulseReply *r = state;
    if (size && count > (limit - r->count) / size) return 0;
    size_t len = size * count;
    char *buf = realloc(r->data, r->count + len + 1);
    if (!buf) return 0;
    r->data = buf;
    memcpy(buf + r->count, bytes, len);
    r->count += len;
    buf[r->count] = 0;
    return len;
}
static int request(const char *url, const char *origin, const char *key, const char *payload, struct PulseReply *out) {
    pthread_once(&once, setup);
    if (strlen(key) > 128 || strpbrk(key, "\r\n")) return CURLE_BAD_FUNCTION_ARGUMENT;
    CURL *curl = curl_easy_init();
    if (!curl) return CURLE_FAILED_INIT;
    char bearer[160];
    snprintf(bearer, sizeof bearer, "Authorization: Bearer %s", key);
    struct curl_slist *headers = curl_slist_append(NULL, bearer);
    if (!headers) { curl_easy_cleanup(curl); return CURLE_OUT_OF_MEMORY; }
    if (payload) {
        struct curl_slist *next = curl_slist_append(headers, "Content-Type: application/json");
        if (!next) { curl_slist_free_all(headers); curl_easy_cleanup(curl); return CURLE_OUT_OF_MEMORY; }
        headers = next;
        char origin_header[256];
        if (snprintf(origin_header, sizeof origin_header, "Origin: %s", origin) >= (int)sizeof origin_header) {
            curl_slist_free_all(headers); curl_easy_cleanup(curl); return CURLE_URL_MALFORMAT;
        }
        next = curl_slist_append(headers, origin_header);
        if (!next) { curl_slist_free_all(headers); curl_easy_cleanup(curl); return CURLE_OUT_OF_MEMORY; }
        headers = next;
        curl_easy_setopt(curl, CURLOPT_POSTFIELDS, payload);
    }
    curl_easy_setopt(curl, CURLOPT_URL, url);
    curl_easy_setopt(curl, CURLOPT_HTTPHEADER, headers);
    curl_easy_setopt(curl, CURLOPT_NOPROXY, "*");
    curl_easy_setopt(curl, CURLOPT_PROXY, "");
    curl_easy_setopt(curl, CURLOPT_FOLLOWLOCATION, 0L);
    curl_easy_setopt(curl, CURLOPT_CONNECTTIMEOUT_MS, 4000L);
    curl_easy_setopt(curl, CURLOPT_TIMEOUT_MS, 8000L);
    curl_easy_setopt(curl, CURLOPT_NOSIGNAL, 1L);
    curl_easy_setopt(curl, CURLOPT_WRITEFUNCTION, receive);
    curl_easy_setopt(curl, CURLOPT_WRITEDATA, out);
    CURLcode code = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &out->status);
    curl_slist_free_all(headers);
    curl_easy_cleanup(curl);
    return code;
}
void pulse_free(struct PulseReply *reply) { free(reply->data); reply->data = NULL; }

#include <arpa/inet.h>
#include <net/if.h>
#include <ifaddrs.h>
#include <sys/socket.h>
#include <sys/sysctl.h>
#include <sys/fcntl.h>
#include <mach/mach.h>
#include <unistd.h>
#include <strings.h>

int pulse_request(const char *url, const char *origin, const char *key, const char *payload, struct PulseReply *out) {
    return request(url, origin, key, payload, out);
}
int pulse_lan_address(const char *ip) {
    struct in_addr v4;
    struct in6_addr v6;
    int family=inet_pton(AF_INET,ip,&v4)==1 ? AF_INET : AF_INET6;
    if (family==AF_INET6 && inet_pton(AF_INET6,ip,&v6)!=1) return 0;
    if ((family==AF_INET && ntohl(v4.s_addr)==INADDR_LOOPBACK) ||
        (family==AF_INET6 && IN6_IS_ADDR_LOOPBACK(&v6))) return 1;
    struct ifaddrs *list;
    if (getifaddrs(&list)!=0) return 0;
    int matched=0;
    for (struct ifaddrs *i=list;i && !matched;i=i->ifa_next) {
        if (!i->ifa_addr || !i->ifa_netmask || !(i->ifa_flags&IFF_UP) || i->ifa_addr->sa_family!=family) continue;
        const char *n=i->ifa_name;
        if (strncmp(n,"en",2) && strncmp(n,"bridge",6) && strncmp(n,"vlan",4) && strncmp(n,"bond",4) && strncmp(n,"ap",2)) continue;
        if (family==AF_INET) {
            uint32_t mask=((struct sockaddr_in *)i->ifa_netmask)->sin_addr.s_addr;
            uint32_t local=((struct sockaddr_in *)i->ifa_addr)->sin_addr.s_addr;
            matched=mask && (local&mask)==(v4.s_addr&mask);
        } else {
            struct in6_addr mask=((struct sockaddr_in6 *)i->ifa_netmask)->sin6_addr;
            struct in6_addr local=((struct sockaddr_in6 *)i->ifa_addr)->sin6_addr;
            if (IN6_IS_ADDR_LINKLOCAL(&v6) && IN6_IS_ADDR_LINKLOCAL(&local)) {matched=1;break;}
            matched=!IN6_IS_ADDR_UNSPECIFIED(&mask);
            for (int k=0;k<16 && matched;k++) matched=((local.s6_addr[k]^v6.s6_addr[k])&mask.s6_addr[k])==0;
        }
    }
    freeifaddrs(list);return matched;
}
int pulse_local(struct PulseLocal *out) {
    mach_port_t host=mach_host_self();
    vm_statistics64_data_t vm;mach_msg_type_number_t vc=HOST_VM_INFO64_COUNT;
    host_cpu_load_info_data_t cpu;mach_msg_type_number_t cc=HOST_CPU_LOAD_INFO_COUNT;
    vm_size_t page;
    int ok=host_statistics64(host,HOST_VM_INFO64,(host_info64_t)&vm,&vc)==KERN_SUCCESS &&
           host_statistics(host,HOST_CPU_LOAD_INFO,(host_info_t)&cpu,&cc)==KERN_SUCCESS && host_page_size(host,&page)==KERN_SUCCESS;
    mach_port_deallocate(mach_task_self(),host);
    if(!ok)return 0;
    out->used=((double)vm.internal_page_count+vm.wire_count+vm.compressor_page_count-vm.purgeable_count)*page;
    out->compressed=(double)vm.compressor_page_count*page;
    out->busy=(uint64_t)cpu.cpu_ticks[CPU_STATE_USER]+cpu.cpu_ticks[CPU_STATE_SYSTEM]+cpu.cpu_ticks[CPU_STATE_NICE];
    out->total=out->busy+cpu.cpu_ticks[CPU_STATE_IDLE];
    size_t size=sizeof(out->pressure);
    sysctlbyname("kern.memorystatus_vm_pressure_level",&out->pressure,&size,NULL,0);
    struct xsw_usage swap;size=sizeof(swap);
    if(!sysctlbyname("vm.swapusage",&swap,&size,NULL,0))out->swap=swap.xsu_used;
    return 1;
}
