#include <limits.h>

int main(void) {
  volatile int value = INT_MAX;
  return value + 1 == INT_MIN ? 0 : 1;
}
