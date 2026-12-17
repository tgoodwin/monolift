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

// PutKeyErr has an error channel, so only the map effect can justify refusal.
func PutKeyErr(m map[string]int) error {
	m["a"] = 42
	return nil
}

func ProbeMapMutationErr() int {
	m := map[string]int{"a": 1}
	if err := PutKeyErr(m); err != nil {
		return -1
	}
	return m["a"]
}

func main() {
	fmt.Println(ProbeMapMutation())
}
