#include "alloc.h"

#include <vector>

int main()
{
	Firebird::MemoryPool::initDefaultPool();

	bool result = false;
	{
		std::vector<int, Firebird::PoolAllocator<int>> vector
		{
			Firebird::PoolAllocator<int>(*getDefaultMemoryPool())
		};

		vector.push_back(1);
		result = vector.size() == 1 && vector[0] == 1;
	}

	return result ? 0 : 1;
}
