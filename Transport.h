#include <stddef.h>
struct PulseReply { char *data; size_t count; long status; };
int pulse_request(const char *url, const char *origin, const char *key, const char *payload, struct PulseReply *out);
void pulse_free(struct PulseReply *reply);

#include <stdint.h>
int pulse_lan_address(const char *ip);
struct PulseLocal { double used, compressed, swap; uint64_t busy, total; int pressure; };
int pulse_local(struct PulseLocal *out);
