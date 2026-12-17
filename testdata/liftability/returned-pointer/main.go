package main

import "fmt"

func MakePtr(start int) *int {
	v := start + 1
	return &v
}

func ProbeReturnedPtr() int {
	p := MakePtr(41)
	return *p
}

func main() {
	fmt.Println(ProbeReturnedPtr())
}
