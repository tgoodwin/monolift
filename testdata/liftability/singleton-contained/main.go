package main

import "fmt"

// Counter is reached only through Increment: callers never read or write n
// directly and always construct the zero value, so a remote singleton started
// from startup state serves every caller exactly as the local object does.
type Counter struct {
	n uint64
}

func (c *Counter) Increment() (uint64, error) {
	c.n++
	return c.n, nil
}

func ProbeContainedCounter() uint64 {
	counter := &Counter{}
	var last uint64
	for i := 0; i < 2; i++ {
		result, err := counter.Increment()
		if err != nil {
			panic(err)
		}
		last = result
	}
	return last
}

func main() {
	fmt.Println(ProbeContainedCounter())
}
