package main

import "fmt"

type Counter struct {
	n uint64
}

func (c *Counter) Increment() (uint64, error) {
	c.n++
	return c.n, nil
}

func ProbeCounter() uint64 {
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

// ProbeCounterCallerInit builds the receiver with runtime state before the
// first call. A remote singleton starts from its own startup state, so it
// cannot see n=5: the local run returns 7 while the remote run returns 2.
func ProbeCounterCallerInit() uint64 {
	counter := &Counter{n: 5}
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

// ProbeCounterDirectRead violates singleton containment: the caller directly
// reads the receiver field after calling Increment through the cut.
func ProbeCounterDirectRead() uint64 {
	counter := &Counter{}
	_, err := counter.Increment()
	if err != nil {
		panic(err)
	}
	return counter.n
}

// ProbeCounterRetryOnError exercises retry after a boundary failure:
// lost-request + retry returns 1, whereas lost-reply-after-execution + retry
// duplicates the increment and returns 2.
func ProbeCounterRetryOnError() uint64 {
	counter := &Counter{}
	first, err := counter.Increment()
	if err != nil {
		second, err2 := counter.Increment()
		if err2 != nil {
			panic(err2)
		}
		return second
	}
	return first
}

func main() {
	counter := &Counter{}
	for range 2 {
		result, err := counter.Increment()
		if err != nil {
			panic(err)
		}
		fmt.Println(result)
	}
}
