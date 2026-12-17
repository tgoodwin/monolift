package main

import "fmt"

var count uint64

func Increment() error {
	count++
	return nil
}

func readCount() uint64 {
	return count
}

func ProbeIncrement() uint64 {
	_ = readCount()
	if err := Increment(); err != nil {
		panic(err)
	}
	return readCount()
}

func main() {
	before := readCount()
	if err := Increment(); err != nil {
		panic(err)
	}
	fmt.Printf("before=%d after=%d\n", before, readCount())
}
