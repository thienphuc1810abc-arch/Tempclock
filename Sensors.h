typedef struct { char name[64]; double celsius; } Reading;
int read_temps(Reading *out, int max);
double cpu_ghz(void);
double ram_used(void);
