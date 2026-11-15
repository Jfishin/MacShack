// cabs: a complex argument, which the API scan cannot describe; bridged by hand (Muck ended on it).
// clang -arch x86_64 check_cabs.c -o /tmp/c && ./ocerz -native /tmp/c   # cabs ok 5.0
#include <complex.h>
#include <stdio.h>

int main(int argc, char **argv) {
    volatile double re = 3.0 + (argc - 1), im = 4.0;   // not folded at compile time
    double r = cabs(re + im * I);
    printf(r == 5.0 ? "cabs ok %.1f\n" : "cabs FAIL %.17g\n", r);
    return r != 5.0;
}
