package main

import "fmt"

func PutKey(m map[string]int) {
	m["a"] = 42
}

func ProbeMapMutation() int {
	m := map[string]int{"a": 1}
	PutKey(m)
	return m["a"]
}

func main() {
	fmt.Println(ProbeMapMutation())
}
