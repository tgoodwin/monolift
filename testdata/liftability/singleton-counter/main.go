package main

import "fmt"

type Counter struct {
	n uint64
}

func (c *Counter) Increment() (uint64, error) {
	c.n++
	return c.n, nil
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
